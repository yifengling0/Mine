// SPDX-License-Identifier: MIT
#include "../../sdk/include/mine/stdio_abi.h"
#include "darwin_errno.hpp"
#include "locale.hpp"
#include "namespace_path.hpp"
#include "streams.hpp"
#include <cstdarg>
#if defined(__OHOS__)
#include "../platform/ohos/native_files.hpp"
#else
#include "process.hpp"
#include "signals.hpp"
#include "../../sdk/include/mine/varargs_abi.h"
#include "../platform/font_resources.hpp"
#endif
#include <algorithm>
#include <atomic>
#include <cerrno>
#include <climits>
#include <cstddef>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <memory>
#include <mutex>
#include <string>
#include <unordered_map>
#include <cwchar>
#include <stdio_ext.h>
#include <sys/wait.h>

namespace mine {
namespace {
using File = mine_stdio_file;
static_assert(sizeof(File) == 152 && offsetof(File, descriptor) == 18 &&
              offsetof(File, offset) == 144);
struct Stream {
    FILE *native;
    File *guest;
    bool owns_guest;
    bool process_pipe = false;
    mine_stdio_state state{};
    std::atomic<int> status{0};
};
std::mutex streams_mutex;
std::unordered_map<File *, std::unique_ptr<Stream>> streams;
int fail(int error = errno) {
    guest_errno = darwin_errno(error);
    return -1;
}
Stream *lookup(File *file) {
    std::lock_guard lock(streams_mutex);
    auto found = streams.find(file);
    if (found == streams.end()) {
        fail(EBADF);
        return nullptr;
    }
    return found->second.get();
}
void applyStreamStatus(Stream &stream) {
    // Inline Darwin getc/putc macros always enter __srget/__swbuf. Native FILE
    // storage and buffers are accessed only by the host adapter.
    stream.guest->read_count = stream.guest->write_count = 0;
    stream.guest->flags = (stream.guest->flags & ~0x20) |
                          stream.status.load(std::memory_order_relaxed);
}
int recordStreamStatus(Stream &stream) {
    const int status = (::feof_unlocked(stream.native) ? 0x20 : 0) |
                       (::ferror_unlocked(stream.native) ? 0x40 : 0);
    stream.status.store(status, std::memory_order_relaxed);
    return status;
}
void synchronize(Stream &stream) {
    ::flockfile(stream.native);
    recordStreamStatus(stream);
    ::funlockfile(stream.native);
    applyStreamStatus(stream);
}
int close_native(FILE *native, bool process_pipe) {
#if defined(__OHOS__)
    if (process_pipe) return fail(ENOTSUP);
    return ::fclose(native);
#else
    return process_pipe ? process_pclose(native) : ::fclose(native);
#endif
}
NamespacePath stream_path(const char *path, bool follow) {
#if defined(__OHOS__)
    return NamespacePath(path, AT_FDCWD, follow, ohos::guestFileRoot());
#else
    return NamespacePath(path, AT_FDCWD, follow);
#endif
}
File *attach(FILE *native, File *guest, int flags, bool process_pipe = false) {
    bool allocated = !guest;
    if (::fileno(native) > SHRT_MAX) {
        close_native(native, process_pipe);
        fail(EOVERFLOW);
        return nullptr;
    }
    if (!guest)
        guest = static_cast<File *>(std::calloc(1, sizeof(File)));
    if (!guest) {
        close_native(native, process_pipe);
        fail(ENOMEM);
        return nullptr;
    }
    try {
        auto stream = std::make_unique<Stream>();
        stream->native = native;
        stream->guest = guest;
        stream->owns_guest = allocated;
        stream->process_pipe = process_pipe;
        guest->flags = flags;
        guest->descriptor = ::fileno(native);
        guest->extra = &stream->state;
        std::lock_guard lock(streams_mutex);
        streams.emplace(guest, std::move(stream));
        return guest;
    } catch (const std::bad_alloc &) {
        close_native(native, process_pipe);
        if (allocated)
            std::free(guest);
        fail(ENOMEM);
        return nullptr;
    }
}
int mode_flags(const char *mode) {
    if (!mode || !*mode || !std::strchr("rwa", *mode)) {
        fail(EINVAL);
        return 0;
    }
    return std::strchr(mode, '+') ? 0x10 : *mode == 'r' ? 4 : 8;
}

struct MemoryStream {
    std::unique_ptr<char[]> owned_buffer;
    char *buffer;
    size_t capacity;
    size_t position = 0;
    size_t length = 0;
    bool binary;
    bool append;
};

File *open_memory(void *buffer, size_t size, const char *mode, File *guest) {
    const int flags = mode_flags(mode);
    if (!flags) return nullptr;
    if (!size || (!buffer && flags != 0x10) || size > std::numeric_limits<off_t>::max()) {
        fail(EINVAL);
        return nullptr;
    }
    bool update = false, binary = false;
    for (const char *character = mode + 1; *character; ++character) {
        if (*character == '+' && !update) update = true;
        else if (*character == 'b' && !binary) binary = true;
        else {
            fail(EINVAL);
            return nullptr;
        }
    }
    std::unique_ptr<MemoryStream> memory;
    try {
        memory = std::make_unique<MemoryStream>();
        if (!buffer) memory->owned_buffer = std::make_unique<char[]>(size);
    } catch (const std::bad_alloc &) {
        fail(ENOMEM);
        return nullptr;
    }
    memory->buffer = buffer ? static_cast<char *>(buffer) : memory->owned_buffer.get();
    memory->capacity = size;
    memory->binary = binary;
    memory->append = *mode == 'a';
    if (*mode == 'r') memory->length = size;
    if (memory->append) memory->position = memory->length = ::strnlen(memory->buffer, size);

    cookie_io_functions_t operations{};
    if (flags != 8) operations.read = [](void *cookie, char *output, size_t count) -> ssize_t {
        auto &state = *static_cast<MemoryStream *>(cookie);
        if (state.position >= state.length) return 0;
        const size_t read = std::min(count, state.length - state.position);
        std::memcpy(output, state.buffer + state.position, read);
        state.position += read;
        return static_cast<ssize_t>(read);
    };
    if (flags != 4) operations.write = [](void *cookie, const char *input, size_t count) -> ssize_t {
        auto &state = *static_cast<MemoryStream *>(cookie);
        if (state.append) state.position = state.length;
        const size_t written = std::min(count, state.capacity - state.position);
        if (!written) return 0;
        std::memcpy(state.buffer + state.position, input, written);
        state.position += written;
        state.length = std::max(state.length, state.position);
        if (!state.binary && state.position < state.capacity && state.buffer[state.position - 1] != 0)
            state.buffer[state.position] = 0;
        return static_cast<ssize_t>(written);
    };
    operations.seek = [](void *cookie, off_t *offset, int origin) -> int {
        auto &state = *static_cast<MemoryStream *>(cookie);
        off_t base = 0;
        switch (origin) {
            case SEEK_SET: break;
            case SEEK_CUR: base = state.position; break;
            case SEEK_END:
                if (*offset > 0) { errno = EINVAL; return -1; }
                base = state.length;
                break;
            default: errno = EINVAL; return -1;
        }
        off_t position;
        if (__builtin_add_overflow(base, *offset, &position) || position < 0 ||
            static_cast<size_t>(position) > state.capacity) {
            errno = EINVAL;
            return -1;
        }
        state.position = position;
        *offset = position;
        return 0;
    };
    operations.close = [](void *cookie) {
        delete static_cast<MemoryStream *>(cookie);
        return 0;
    };
    FILE *native = ::fopencookie(memory.get(), mode, operations);
    if (!native) { fail(); return nullptr; }
    char *contents = memory.release()->buffer;
    if (::setvbuf(native, nullptr, _IONBF, 0)) {
        const int error = errno;
        ::fclose(native);
        fail(error ? error : EINVAL);
        return nullptr;
    }
    File *file = attach(native, guest, flags | 2);
    if (file && *mode == 'w') contents[0] = 0;
    return file;
}

File *host_fmemopen(void *buffer, size_t size, const char *mode) {
    return open_memory(buffer, size, mode, nullptr);
}

int host_stdio_init(File *in, File *out, File *error) {
    return attach(stdin, in, 4) && attach(stdout, out, 8) && attach(stderr, error, 8 | 2) ? 0 : -1;
}
File *open_file(const char *path, const char *mode, int fd, int operation, File *guest) {
    int flags = mode_flags(mode);
    if (!flags)
        return nullptr;
    auto name = stream_path(operation == 0 ? path : nullptr, *mode == 'r' || !std::strchr(mode, 'x'));
    if (name.error()) { fail(name.error()); return nullptr; }
    FILE *native = operation == 0   ? ::fopen(name.get(), mode)
                   : operation == 1 ? ::fdopen(fd, mode)
                                    : ::tmpfile();
#if !defined(__OHOS__)
    if (!native && errno==ENOENT && operation==0 && flags==4) {
        auto resource = readonly_bundle_resource(name.get());
        if (resource.empty()) resource = readonly_font_resource(path);
        errno = ENOENT;
        if(!resource.empty())native=::fopen(resource.c_str(),mode);
    }
#endif
    if (!native) {
        fail();
        return nullptr;
    }
    return attach(native, guest, flags);
}
File *host_fopen(const char *path, const char *mode, int fd, int operation) {
#if defined(__OHOS__)
    if (operation == 3) {
        fail(ENOTSUP);
        return nullptr;
    }
#endif
    return open_file(path, mode, fd, operation, nullptr);
}
File *open_pipe(const char *command, const char *mode, File *guest) {
#if defined(__OHOS__)
    (void)command;
    (void)mode;
    (void)guest;
    fail(ENOTSUP);
    return nullptr;
#else
    // This adapter executes host /bin/sh, not a Darwin Mach-O subprocess.
    // The portable unidirectional modes are the exercised contract.
    if (!command || !mode || (std::strcmp(mode, "r") && std::strcmp(mode, "w"))) {
        fail(EINVAL);
        return nullptr;
    }
    FILE *native = process_popen(command, mode);
    if (!native) {
        fail();
        return nullptr;
    }
    return attach(native, guest, *mode == 'r' ? 4 : 8, true);
#endif
}
File *host_popen(const char *command, const char *mode) { return open_pipe(command, mode, nullptr); }
int close_pipe(File *file, void **locale, bool &consumed) {
    std::unique_ptr<Stream> stream;
    {
        std::lock_guard lock(streams_mutex);
        auto found = streams.find(file);
        if (found == streams.end()) return fail(EBADF);
        if (!found->second->process_pipe) return fail(EINVAL);
        // Take ownership before waiting: exactly one close consumes the pipe.
        stream = std::move(found->second);
        streams.erase(found);
        consumed = true;
    }
    *locale = stream->state.locale;
    stream->state.locale = nullptr;
    int status = close_native(stream->native, true);
    if (status < 0) fail();
    if (stream->owns_guest) std::free(file);
    if (status < 0) return -1;
    // Linux and Darwin share the exit-code bits but not all signal numbers.
#if !defined(__OHOS__)
    if (WIFSIGNALED(status))
        return guest_signal_number(WTERMSIG(status)) | (WCOREDUMP(status) ? 0x80 : 0);
#endif
    return WEXITSTATUS(status) << 8;
}
int host_pclose(File *file, void **locale) {
    bool consumed = false;
    return close_pipe(file, locale, consumed);
}
File *reopen_file(const char *path, const char *mode, File *file, bool &consumed) {
    int flags = mode_flags(mode);
    auto *stream = lookup(file);
    if (!flags || !stream)
        return nullptr;
    consumed = true;
    auto name = stream_path(path, *mode == 'r' || !std::strchr(mode, 'x'));
    if (name.error()) {
        // freopen consumes the original stream even when the new path fails.
        // A resolver-detected loop must obey the same close/owned-pipe rules.
        int error = name.error();
        bool owned = stream->owns_guest;
        close_native(stream->native, stream->process_pipe);
        { std::lock_guard lock(streams_mutex); streams.erase(file); }
        if (owned) std::free(file);
        fail(error);
        return nullptr;
    }
    FILE *native;
    if (file->descriptor == -1) {
        ::fclose(stream->native);
        native = path ? ::fopen(name.get(), mode) : nullptr;
        if (!path) errno = EBADF;
    } else {
#if defined(__OHOS__)
        native = ::freopen(name.get(), mode, stream->native);
#else
        native = process_freopen(name.get(), mode, stream->native);
#endif
    }
    if (!native) {
        fail();
        bool owned = stream->owns_guest;
        {
            std::lock_guard lock(streams_mutex);
            streams.erase(file);
        }
        if (owned)
            std::free(file);
        return nullptr;
    }
    stream->native = native;
    stream->process_pipe = false;
    stream->state = {};
    file->flags = flags;
    file->descriptor = ::fileno(native);
    synchronize(*stream);
    return file;
}
File *host_freopen(const char *path, const char *mode, File *file) {
    bool consumed = false;
    return reopen_file(path, mode, file, consumed);
}
#if !defined(__OHOS__)
int host_vfscanf(File *file,const char *format,unsigned gp,unsigned fp,void *overflow,
                 void *registers,void *token) {
    auto *stream=lookup(file);if(!stream)return EOF;
    LocaleScope locale(token);if(!locale)return EOF;
    if(!stream->state.orientation)stream->state.orientation=-1;
    static_assert(sizeof(va_list)==sizeof(mine_va_list));
    mine_va_list fields{gp,fp,overflow,registers};va_list native;
    std::memcpy(native,&fields,sizeof(native));
    int previous=errno;errno=0;
    int result=::vfscanf(stream->native,format,native);
    if(errno)guest_errno=darwin_errno(errno);
    errno=previous;va_end(native);
    synchronize(*stream);
    return result;
}
#endif
int host_fclose(File *file) {
    auto *stream = lookup(file);
    if (!stream)
        return -1;
    int status = close_native(stream->native, stream->process_pipe);
    // fclose reports stream-close success, not the child's exit code.
    int result = stream->process_pipe ? (status < 0 ? EOF : 0) : status;
    if (result)
        fail();
    bool owned = stream->owns_guest;
    {
        std::lock_guard lock(streams_mutex);
        streams.erase(file);
    }
    if (owned)
        std::free(file);
    return result;
}
size_t host_ftransfer(void *data, size_t size, size_t count, File *file, int write) {
    if (!size || !count)
        return 0;
    auto *stream = lookup(file);
    if (!stream)
        return 0;
    if (count > SIZE_MAX / size) {
        fail(EOVERFLOW);
        file->flags |= 0x40;
        return 0;
    }
    size_t result = write ? ::fwrite(data, size, count, stream->native)
                          : ::fread(data, size, count, stream->native);
    if (result < count && ::ferror(stream->native))
        fail();
    synchronize(*stream);
    return result;
}
int performCharacter(Stream &stream, int value, int operation) {
    ::flockfile(stream.native);
    int result = operation == 0   ? ::getc_unlocked(stream.native)
                 : operation == 1 ? ::putc_unlocked(value, stream.native)
                                  : ::ungetc(value, stream.native);
    const int error = errno;
    const int status = recordStreamStatus(stream);
    ::funlockfile(stream.native);
    if (result == EOF && (status & 0x40))
        fail(error);
    return result;
}
int host_fcharacter(File *file, int value, int operation) {
    auto *stream = lookup(file);
    if (!stream)
        return EOF;
    int result = performCharacter(*stream, value, operation);
    applyStreamStatus(*stream);
    return result;
}
int host_fflush(File *file) {
    auto *stream = file ? lookup(file) : nullptr;
    if (file && !stream)
        return EOF;
    int result = ::fflush(stream ? stream->native : nullptr);
    if (result)
        fail();
    if (stream)
        synchronize(*stream);
    return result;
}
int host_fstatus(File *file, int operation) {
    auto *stream = lookup(file);
    if (!stream)
        return operation == 0 ? 1 : -1;
    if (operation == 2) {
        ::clearerr(stream->native);
        file->flags &= ~0x60;
    }
    if (operation == 4) {
        ::flockfile(stream->native);
#if defined(__OHOS__)
        const int result = ::__fpurge(stream->native);
        const int purgeError = errno;
#else
        ::__fpurge(stream->native);
#endif
        recordStreamStatus(*stream);
        ::funlockfile(stream->native);
        applyStreamStatus(*stream);
#if defined(__OHOS__)
        return result ? fail(purgeError) : 0;
#else
        return 0;
#endif
    }
    synchronize(*stream);
    if (operation == 0)
        return !!(file->flags & 0x40);
    if (operation == 1)
        return !!(file->flags & 0x20);
    if (operation == 3)
        return ::fileno(stream->native);
    return 0;
}
int64_t host_fposition(File *file, int operation, int64_t offset, int origin) {
    auto *stream = lookup(file);
    if (!stream)
        return -1;
    int64_t result =
        operation ? ::fseeko(stream->native, offset, origin) : ::ftello(stream->native);
    if (result == -1)
        fail();
    synchronize(*stream);
    return result;
}
int host_fbuffer(File *file, char *buffer, int mode, size_t size) {
    auto *stream = lookup(file);
    if (!stream)
        return -1;
    if (mode < 0 || mode > 2)
        return fail(EINVAL);
    const int modes[] = {_IOFBF, _IOLBF, _IONBF};
    int result = ::setvbuf(stream->native, buffer, modes[mode], size);
    if (result) {
        fail();
        return result;
    }
    file->flags = (file->flags & ~3) | (mode == 1 ? 1 : mode == 2 ? 2 : 0);
    return 0;
}
int host_flock(File *file, int operation) {
    auto *stream = lookup(file);
    if (!stream)
        return -1;
    if (operation == 0)
        ::flockfile(stream->native);
    else if (operation == 1)
        return ::ftrylockfile(stream->native);
    else
        ::funlockfile(stream->native);
    return 0;
}
} // namespace
int attach_standard_streams(mine_stdio_file *input, mine_stdio_file *output,
                            mine_stdio_file *error) {
    return host_stdio_init(input, output, error);
}
int open_stream(const char *path, const char *mode, int fd, int operation, mine_stdio_file *stream) {
    if (operation == 3) return open_pipe(path, mode, stream) ? 0 : -1;
    return open_file(path, mode, fd, operation, stream) ? 0 : -1;
}
int open_memory_stream(void *buffer, size_t size, const char *mode, mine_stdio_file *stream) {
    return open_memory(buffer, size, mode, stream) ? 0 : -1;
}
int reopen_stream(const char *path, const char *mode, mine_stdio_file *stream, bool &closed) {
    bool consumed = false;
    const bool success = reopen_file(path, mode, stream, consumed) != nullptr;
    closed = !success && consumed;
    return success ? 0 : -1;
}
int close_pipe_stream(mine_stdio_file *stream, bool &closed) {
    void *locale = nullptr;
    const int status = close_pipe(stream, &locale, closed);
    if (locale) guest_freelocale(locale);
    return status;
}
int set_stream_buffer(mine_stdio_file *stream, char *buffer, int mode, size_t size) {
    return host_fbuffer(stream, buffer, mode, size);
}
int close_stream(mine_stdio_file *stream) { return host_fclose(stream); }
size_t read_stream(void *bytes, size_t width, size_t count, mine_stdio_file *stream) {
    return host_ftransfer(bytes, width, count, stream, 0);
}
size_t write_stream(const void *bytes, size_t width, size_t count, mine_stdio_file *stream) {
    return host_ftransfer(const_cast<void *>(bytes), width, count, stream, 1);
}
int flush_stream(mine_stdio_file *stream) {
    return host_fflush(stream);
}
int stream_status(mine_stdio_file *stream, int operation) {
    return host_fstatus(stream, operation);
}
int stream_character(mine_stdio_file *stream, int value, int operation) {
    auto *state = lookup(stream);
    return state ? performCharacter(*state, value, operation) : EOF;
}
void sync_stream_character_status(mine_stdio_file *stream) {
    if (auto *state = lookup(stream))
        applyStreamStatus(*state);
}
int stream_wide_character(mine_stdio_file *file, int value, int operation, void *locale) {
    auto *stream = lookup(file);
    if (!stream)
        return operation == MINE_WIDE_STREAM_ORIENT ? 0 : int(WEOF);
    LocaleScope selected(locale);
    if (!selected)
        return operation == MINE_WIDE_STREAM_ORIENT ? 0 : int(WEOF);
    const int orientation = ::fwide(stream->native, operation == MINE_WIDE_STREAM_ORIENT ? value : 1);
    stream->state.orientation = orientation;
    if (operation == MINE_WIDE_STREAM_ORIENT)
        return orientation;
    if (orientation <= 0)
        return int(WEOF);
    const int previous = errno;
    errno = 0;
    wint_t result = WEOF;
    switch (operation) {
    case MINE_WIDE_STREAM_READ:
        result = ::fgetwc(stream->native);
        break;
    case MINE_WIDE_STREAM_WRITE:
        result = ::fputwc(wchar_t(value), stream->native);
        break;
    case MINE_WIDE_STREAM_PUSH:
        result = ::ungetwc(wint_t(value), stream->native);
        break;
    default:
        errno = EINVAL;
    }
    if (result == WEOF && errno) fail();
    errno = previous;
    synchronize(*stream);
    return int(result);
}
long long stream_position(mine_stdio_file *stream, int operation, long long offset, int origin) {
    return host_fposition(stream, operation, offset, origin);
}
uintptr_t stream_symbol(const std::string &name) {
#define STREAM(symbol)                                                                             \
    if (name == "_mine_host_" #symbol)                                                             \
    return reinterpret_cast<uintptr_t>(&host_##symbol)
    STREAM(stdio_init);
    STREAM(fopen);
    STREAM(fmemopen);
    STREAM(popen);
    STREAM(pclose);
#if !defined(__OHOS__)
    STREAM(vfscanf);
#endif
    STREAM(freopen);
    STREAM(fclose);
    STREAM(ftransfer);
    STREAM(fcharacter);
    STREAM(fflush);
    STREAM(fstatus);
    STREAM(fposition);
    STREAM(fbuffer);
    STREAM(flock);
#undef STREAM
    return 0;
}
} // namespace mine
