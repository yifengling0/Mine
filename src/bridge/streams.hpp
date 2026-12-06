// SPDX-License-Identifier: MIT
#pragma once
#include <cstddef>
#include <cstdint>
#include <string>

struct mine_stdio_file;
namespace mine {
int attach_standard_streams(mine_stdio_file *input, mine_stdio_file *output, mine_stdio_file *error);
int open_stream(const char *path, const char *mode, int fd, int operation, mine_stdio_file *stream);
int open_memory_stream(void *buffer, size_t size, const char *mode, mine_stdio_file *stream);
int close_stream(mine_stdio_file *stream);
size_t read_stream(void *bytes, size_t width, size_t count, mine_stdio_file *stream);
size_t write_stream(const void *bytes, size_t width, size_t count, mine_stdio_file *stream);
int flush_stream(mine_stdio_file *stream);
int stream_status(mine_stdio_file *stream, int operation);
int stream_character(mine_stdio_file *stream, int value, int operation);
void sync_stream_character_status(mine_stdio_file *stream);
int stream_wide_character(mine_stdio_file *stream, int value, int operation, void *locale);
long long stream_position(mine_stdio_file *stream, int operation, long long offset, int origin);
int reopen_stream(const char *path, const char *mode, mine_stdio_file *stream, bool &closed);
int close_pipe_stream(mine_stdio_file *stream, bool &closed);
int set_stream_buffer(mine_stdio_file *stream, char *buffer, int mode, size_t size);
uintptr_t stream_symbol(const std::string &);
}
