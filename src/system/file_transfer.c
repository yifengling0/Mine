/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/uio.h>
#include <unistd.h>

extern int mine_host_mknodat(int, const char *, mode_t, dev_t);
extern ssize_t mine_host_preadv(int, const struct iovec *, int, off_t);
extern ssize_t mine_host_pwritev(int, const struct iovec *, int, off_t);
extern void mine_host_sync(void);
extern int mine_host_chroot(const char *);

int mknodat(int fd, const char *path, mode_t mode, dev_t dev) {
    return mine_host_mknodat(fd, path, mode, dev);
}
int mknod(const char *path, mode_t mode, dev_t dev) {
    return mine_host_mknodat(AT_FDCWD, path, mode, dev);
}

ssize_t preadv(int fd, const struct iovec *iov, int iovcnt, off_t offset) {
    return mine_host_preadv(fd, iov, iovcnt, offset);
}
ssize_t pwritev(int fd, const struct iovec *iov, int iovcnt, off_t offset) {
    return mine_host_pwritev(fd, iov, iovcnt, offset);
}
void sync(void) { mine_host_sync(); }
int chroot(const char *path) { return mine_host_chroot(path); }
struct sf_hdtr {
    struct iovec *headers;
    int hdr_cnt;
    struct iovec *trailers;
    int trl_cnt;
};
int sendfile(int fd, int s, off_t offset, off_t *len, struct sf_hdtr *hdtr, int flags) {
    (void)flags;
    if (!len || offset < 0) { errno = EINVAL; return -1; }
    off_t requested = *len;
    off_t sent = 0;
    if (hdtr && hdtr->headers && hdtr->hdr_cnt > 0) {
        ssize_t n = writev(s, hdtr->headers, hdtr->hdr_cnt);
        if (n < 0) { *len = sent; return -1; }
        sent += n;
    }
    char buf[16384];
    off_t pos = offset;
    for (;;) {
        size_t chunk = sizeof(buf);
        if (requested > 0 && (off_t)chunk > requested - (pos - offset))
            chunk = (size_t)(requested - (pos - offset));
        if (requested > 0 && chunk == 0) break;
        ssize_t r = pread(fd, buf, chunk, pos);
        if (r < 0) { *len = sent; return -1; }
        if (r == 0) break;
        ssize_t off = 0;
        while (off < r) {
            ssize_t w = write(s, buf + off, (size_t)(r - off));
            if (w <= 0) { if (!w) errno = EIO; *len = sent; return -1; }
            off += w;
            sent += w;
        }
        pos += r;
    }
    if (hdtr && hdtr->trailers && hdtr->trl_cnt > 0) {
        ssize_t n = writev(s, hdtr->trailers, hdtr->trl_cnt);
        if (n < 0) { *len = sent; return -1; }
        sent += n;
    }
    *len = sent;
    return 0;
}
