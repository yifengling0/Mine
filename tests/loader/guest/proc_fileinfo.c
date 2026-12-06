/* SPDX-License-Identifier: MIT */
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <stdio.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define CHECK(condition) do { \
    if (!(condition)) { \
        fprintf(stderr, "proc file info line %d: %s (errno %d)\n", __LINE__, #condition, errno); \
        return 1; \
    } \
} while (0)

int main(int argc, char **argv) {
    CHECK(argc == 2);
    int fd = open(argv[1], O_CREAT | O_RDWR | O_CLOEXEC, 0600);
    CHECK(fd >= 0 && !ftruncate(fd, 16384) && lseek(fd, 17, SEEK_SET) == 17);
    struct stat st;
    CHECK(!fstat(fd, &st));

    struct vnode_fdinfowithpath info;
    CHECK(proc_pidfdinfo(getpid(), fd, PROC_PIDFDVNODEPATHINFO, &info, sizeof(info)) == sizeof(info));
    CHECK(info.pfi.fi_offset == 17 && info.pfi.fi_type == PROX_FDTYPE_VNODE);
    CHECK(info.pfi.fi_status & PROC_FP_CLEXEC);
    CHECK(info.pvip.vip_vi.vi_stat.vst_ino == st.st_ino && info.pvip.vip_vi.vi_stat.vst_size == 16384);
    CHECK(!strcmp(info.pvip.vip_path, argv[1]));

    struct vnode_fdinfo brief;
    CHECK(proc_pidfdinfo(getpid(), fd, PROC_PIDFDVNODEINFO, &brief, sizeof(brief)) == sizeof(brief));
    CHECK(brief.pvi.vi_stat.vst_ino == st.st_ino);
    CHECK(!proc_pidfdinfo(getpid(), fd, PROC_PIDFDVNODEPATHINFO, &brief, sizeof(brief)) && errno == ENOMEM);
    char *mapped = mmap(NULL, 16384, PROT_READ, MAP_PRIVATE, fd, 0);
    CHECK(mapped != MAP_FAILED && !close(fd));
    char name[1024];
    CHECK(!proc_regionfilename(getpid(), (uintptr_t)mapped, name, sizeof(name) - 1) && errno == ENOMEM);
    CHECK(proc_regionfilename(getpid(), (uintptr_t)mapped + 128, name, sizeof(name)) == (int)strlen(argv[1]));
    CHECK(!strcmp(name, argv[1]) && !munmap(mapped, 16384));
    CHECK(!proc_pidfdinfo(getpid(), -1, PROC_PIDFDVNODEINFO, &brief, sizeof(brief)) && errno == EBADF);
    puts("libproc file descriptors and mapped paths passed");
    return 0;
}
