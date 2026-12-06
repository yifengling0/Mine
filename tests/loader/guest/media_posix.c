/* SPDX-License-Identifier: MIT */
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
#include <netdb.h>
#include <netinet/in.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/attr.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/xattr.h>
#include <unistd.h>

_Static_assert(sizeof(struct sockaddr_in) == 16, "Darwin IPv4 ABI");
_Static_assert(sizeof(struct sockaddr_in6) == 28, "Darwin IPv6 ABI");
_Static_assert(sizeof(struct sockaddr_storage) == 128, "Darwin address storage ABI");
_Static_assert(sizeof(struct addrinfo) == 48, "Darwin resolver ABI");
_Static_assert(offsetof(glob_t, gl_pathv) == 32 && sizeof(glob_t) == 88, "Darwin glob ABI");
#define CHECK(expression)                                                                          \
    do {                                                                                           \
        if (!(expression)) {                                                                       \
            fprintf(stderr, "media-posix:%d: %s (errno %d)\n", __LINE__, #expression, errno);      \
            return 1;                                                                              \
        }                                                                                          \
    } while (0)

static int timeout(int fd) {
    struct timeval wait = {1, 0};
    return setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof(wait));
}
static int sockets(void) {
    struct addrinfo hints = {0}, *address = NULL;
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_flags = AI_NUMERICHOST | AI_NUMERICSERV;
    CHECK(!getaddrinfo("127.0.0.1", "0", &hints, &address));
    CHECK(address && address->ai_family == AF_INET && address->ai_socktype == SOCK_STREAM &&
          address->ai_protocol == IPPROTO_TCP &&
          address->ai_addrlen == sizeof(struct sockaddr_in) &&
          address->ai_addr->sa_len == sizeof(struct sockaddr_in));
    int server = socket(AF_INET, SOCK_STREAM, 0), one = 1;
    CHECK(server >= 0 && !setsockopt(server, SOL_SOCKET, SO_REUSEADDR, &one, sizeof(one)) &&
          !bind(server, address->ai_addr, address->ai_addrlen) && !listen(server, 1));
    freeaddrinfo(address);
    struct sockaddr_in local = {0}, peer = {0};
    socklen_t length = sizeof(local);
    CHECK(!getsockname(server, (struct sockaddr *)&local, &length) && length == sizeof(local) &&
          local.sin_len == sizeof(local) && local.sin_family == AF_INET && local.sin_port);
    unsigned char prefix[2] = {0};
    length = sizeof(prefix);
    CHECK(!getsockname(server, (struct sockaddr *)prefix, &length) && length == sizeof(local) &&
          prefix[0] == sizeof(local) && prefix[1] == AF_INET);
    int listening = 0;
    length = sizeof(listening);
    CHECK(!getsockopt(server, SOL_SOCKET, SO_ACCEPTCONN, &listening, &length) && listening == 1);
    int client = socket(AF_INET, SOCK_STREAM, 0);
    CHECK(client >= 0 && !connect(client, (struct sockaddr *)&local, sizeof(local)));
    length = sizeof(peer);
    int accepted = accept(server, (struct sockaddr *)&peer, &length);
    CHECK(accepted >= 0 && length == sizeof(peer) && peer.sin_family == AF_INET && peer.sin_port &&
          !timeout(accepted));
    length = sizeof(peer);
    CHECK(!getpeername(client, (struct sockaddr *)&peer, &length) &&
          peer.sin_port == local.sin_port);
    char data[16] = {0};
    CHECK(send(client, "abcdef", 6, 0) == 6 && recv(accepted, data, 3, MSG_PEEK) == 3 &&
          !memcmp(data, "abc", 3) && recv(accepted, data, 6, MSG_WAITALL) == 6 &&
          !memcmp(data, "abcdef", 6) && !shutdown(client, SHUT_WR) &&
          recv(accepted, data, 1, 0) == 0);
    CHECK(!close(client) && !close(accepted) && !close(server));

    server = socket(AF_INET, SOCK_DGRAM, 0);
    client = socket(AF_INET, SOCK_DGRAM, 0);
    local.sin_port = 0;
    CHECK(server >= 0 && client >= 0 && !timeout(server) && !timeout(client) &&
          !bind(server, (struct sockaddr *)&local, sizeof(local)));
    length = sizeof(local);
    CHECK(!getsockname(server, (struct sockaddr *)&local, &length));
    CHECK(recv(server, data, sizeof(data), MSG_DONTWAIT) == -1 && errno == EAGAIN);
    CHECK(send(client, "x", 1, 0) == -1 && errno == EDESTADDRREQ);
    CHECK(sendto(client, "udp", 3, 0, (struct sockaddr *)&local, sizeof(local)) == 3);
    length = sizeof(peer);
    CHECK(recvfrom(server, data, sizeof(data), 0, (struct sockaddr *)&peer, &length) == 3 &&
          !memcmp(data, "udp", 3) && length == sizeof(peer) && peer.sin_family == AF_INET &&
          sendto(server, "reply", 5, 0, (struct sockaddr *)&peer, length) == 5 &&
          recv(client, data, sizeof(data), 0) == 5 && !memcmp(data, "reply", 5));
    CHECK(setsockopt(server, SOL_SOCKET, 0x7fffffff, &one, sizeof(one)) == -1 &&
          errno == ENOPROTOOPT);
    CHECK(send(server, data, 1, 0x40000000) == -1 && errno == EOPNOTSUPP);
    CHECK(!close(client) && !close(server));
    CHECK(socket(255, SOCK_DGRAM, 0) == -1 && errno == EAFNOSUPPORT);
    CHECK(recv(-1, data, sizeof(data), 0) == -1 && errno == EBADF);

    hints.ai_family = AF_INET6;
    address = NULL;
    CHECK(!getaddrinfo("::1", "443", &hints, &address) && address &&
          address->ai_addrlen == sizeof(struct sockaddr_in6) && address->ai_family == AF_INET6 &&
          address->ai_addr->sa_len == sizeof(struct sockaddr_in6) &&
          address->ai_addr->sa_family == AF_INET6);
    char host[128], service[32];
    CHECK(!getnameinfo(address->ai_addr, address->ai_addrlen, host, sizeof(host), service,
                       sizeof(service), NI_NUMERICHOST | NI_NUMERICSERV) &&
          !strcmp(host, "::1") && !strcmp(service, "443"));
    CHECK(getnameinfo(address->ai_addr, address->ai_addrlen, host, 1, service, sizeof(service),
                      NI_NUMERICHOST | NI_NUMERICSERV) == EAI_OVERFLOW);
    freeaddrinfo(address);
    hints.ai_family = AF_INET;
    address = (void *)1;
    CHECK(getaddrinfo("not-a-numeric-host", "80", &hints, &address) == EAI_NONAME && !address);
    hints.ai_flags = 0x40000000;
    CHECK(getaddrinfo("127.0.0.1", "80", &hints, &address) == EAI_BADFLAGS && !address);
    hints.ai_flags = 0;
    hints.ai_family = 255;
    CHECK(getaddrinfo("127.0.0.1", "80", &hints, &address) == EAI_FAMILY && !address);
    CHECK(gai_strerror(EAI_NONAME) && *gai_strerror(EAI_NONAME));
    freeaddrinfo(NULL);
    return 0;
}

static int error_calls, callback_errno;
static int on_error(const char *path, int error) {
    if (path && *path)
        ++error_calls;
    callback_errno = error;
    return 1;
}

static int alternate_opens, alternate_closes, alternate_reads, alternate_stats;
static void *alternate_open(const char *path) {
    ++alternate_opens;
    if (!strcmp(path, "denied/")) {
        errno = EACCES;
        return NULL;
    }
    return opendir(path);
}
static struct dirent *alternate_read(void *directory) {
    ++alternate_reads;
    return readdir(directory);
}
static void alternate_close(void *directory) {
    ++alternate_closes;
    closedir(directory);
}
static int alternate_lstat(const char *path, struct stat *result) {
    ++alternate_stats;
    return lstat(path, result);
}

static int globbing(void) {
    char directory[] = "mine-media-posix-XXXXXX";
    CHECK(mkdtemp(directory));
    char *original = getcwd(NULL, 0);
    CHECK(original && !chdir(directory));
    const char *names[] = {"a.txt", "b.txt", "literal*"};
    for (unsigned i = 0; i < 3; ++i) {
        int fd = open(names[i], O_CREAT | O_EXCL | O_WRONLY, 0600);
        CHECK(fd >= 0 && !close(fd));
    }
    CHECK(!mkdir("sub", 0700));
    int attributes = open("a.txt", O_RDWR);
    CHECK(attributes >= 0);
    struct attrlist request = {.bitmapcount = ATTR_BIT_MAP_COUNT, .commonattr = ATTR_CMN_MODTIME |
        ATTR_CMN_ACCTIME | ATTR_CMN_FNDRINFO | ATTR_CMN_ACCESSMASK};
    struct {
        struct timespec modified, accessed;
        unsigned char finder[32];
        uint32_t mode;
    } metadata = {{1700000000, 321}, {1699999000, 100}, {'T','E','X','T'}, 0640};
    CHECK(fsetattrlist(attributes, &request, &metadata, offsetof(typeof(metadata), mode), 0) == -1 &&
          errno == EINVAL);
    struct stat info;
    CHECK(!fstat(attributes, &info) && !(info.st_mode & 0040));
    CHECK(!rename("a.txt", "renamed.txt"));
    CHECK(!fsetattrlist(attributes, &request, &metadata, offsetof(typeof(metadata), mode)+sizeof(metadata.mode), 0));
    CHECK(!fstat(attributes, &info) && (info.st_mode & 0777) == 0640 &&
          info.st_mtimespec.tv_sec == metadata.modified.tv_sec &&
          info.st_mtimespec.tv_nsec == metadata.modified.tv_nsec &&
          info.st_atimespec.tv_sec == metadata.accessed.tv_sec);
    unsigned char finder[32];
    CHECK(fgetxattr(attributes, XATTR_FINDERINFO_NAME, finder, sizeof(finder), 0, 0) == sizeof(finder) &&
          !memcmp(finder, metadata.finder, sizeof(finder)));
    request.commonattr = ATTR_CMN_ACCESSMASK;
    metadata.mode = 0600;
    CHECK(!setattrlist("renamed.txt", &request, &metadata.mode, sizeof(metadata.mode), 0));
    CHECK(!fstat(attributes, &info) && (info.st_mode & 0777) == 0600);
    request.commonattr = ATTR_CMN_CRTIME;
    CHECK(fsetattrlist(attributes, &request, &metadata.modified, sizeof(metadata.modified), 0) == -1 &&
          errno == ENOTSUP);
    CHECK(!close(attributes) && !rename("renamed.txt", "a.txt"));
    glob_t paths = {0};
    paths.gl_offs = 2;
    CHECK(!glob("*.txt", GLOB_DOOFFS, NULL, &paths) && paths.gl_pathc == 2 &&
          paths.gl_matchc == 2 && paths.gl_offs == 2 && !paths.gl_pathv[0] && !paths.gl_pathv[1] &&
          !strcmp(paths.gl_pathv[2], "a.txt") && !strcmp(paths.gl_pathv[3], "b.txt") &&
          !paths.gl_pathv[4] && (paths.gl_flags & GLOB_MAGCHAR));
    char *first = paths.gl_pathv[2];
    CHECK(!glob("literal\\*", GLOB_DOOFFS | GLOB_APPEND, NULL, &paths) && paths.gl_pathc == 3 &&
          paths.gl_pathv[2] == first && !strcmp(paths.gl_pathv[4], "literal*") &&
          !paths.gl_pathv[5]);
    CHECK(glob("missing-directory/*", GLOB_DOOFFS | GLOB_APPEND, on_error, &paths) ==
              GLOB_ABORTED &&
          error_calls == 1 && callback_errno == ENOENT && paths.gl_pathc == 3 &&
          paths.gl_pathv[2] == first);
    globfree(&paths);
    CHECK(!paths.gl_pathv && !paths.gl_pathc);
    globfree(&paths);
    memset(&paths, 0, sizeof(paths));
    CHECK(glob("missing-*", 0, NULL, &paths) == GLOB_NOMATCH && !paths.gl_pathv && !paths.gl_pathc);
    globfree(&paths);
    CHECK(!glob("missing-*", GLOB_NOCHECK, NULL, &paths) && paths.gl_pathc == 1 &&
          !strcmp(paths.gl_pathv[0], "missing-*") && !paths.gl_matchc);
    globfree(&paths);
    CHECK(!glob("sub", GLOB_MARK, NULL, &paths) && paths.gl_pathc == 1 &&
          !strcmp(paths.gl_pathv[0], "sub/"));
    globfree(&paths);
    CHECK(glob("*", GLOB_ALTDIRFUNC, NULL, &paths) == GLOB_NOSYS);
    globfree(&paths);
    paths.gl_opendir = alternate_open;
    paths.gl_readdir = alternate_read;
    paths.gl_closedir = alternate_close;
    paths.gl_lstat = alternate_lstat;
    paths.gl_stat = stat;
    CHECK(!glob("*.txt", GLOB_ALTDIRFUNC, NULL, &paths) && paths.gl_pathc == 2 &&
          alternate_opens == 1 && alternate_closes == 1 && alternate_reads >= 3 &&
          alternate_stats == 2);
    globfree(&paths);
    CHECK(glob("denied/*", GLOB_ALTDIRFUNC, on_error, &paths) == GLOB_ABORTED &&
          error_calls == 2 && callback_errno == EACCES);
    globfree(&paths);
#if defined(__BLOCKS__)
    __block unsigned block_calls = 0;
    __block int block_error = 0;
    int (^ignore_error)(const char *, int) = ^int(const char *path, int error) {
        if (!strcmp(path, "denied/"))
            ++block_calls;
        block_error = error;
        return 0;
    };
    CHECK(glob_b("denied/*", GLOB_ALTDIRFUNC, ignore_error, &paths) == GLOB_NOMATCH &&
          block_calls == 1 && block_error == EACCES);
    globfree(&paths);
    CHECK(glob_b("denied/*", GLOB_ALTDIRFUNC | GLOB_ERR, ignore_error, &paths) == GLOB_ABORTED &&
          block_calls == 2);
    globfree(&paths);
    CHECK(glob_b("denied/*", GLOB_ALTDIRFUNC, NULL, &paths) == GLOB_NOMATCH);
    globfree(&paths);
#endif
    CHECK(!glob("trailing\\", GLOB_NOCHECK, NULL, &paths) &&
          !strcmp(paths.gl_pathv[0], "trailing\\"));
    globfree(&paths);
    for (unsigned i = 0; i < 3; ++i)
        CHECK(!unlink(names[i]));
    CHECK(!rmdir("sub") && !chdir(original) && !rmdir(directory));
    free(original);
    return 0;
}
int main(void) {
    if (sockets() || globbing())
        return 1;
    puts("media-posix:TCP UDP numeric IPv4 IPv6 errno glob append offsets callbacks cleanup");
    return 0;
}
