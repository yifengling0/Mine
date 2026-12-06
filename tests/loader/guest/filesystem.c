/* SPDX-License-Identifier: MIT */
#include <copyfile.h>
#include <sys/xattr.h>
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <mach/mach.h>
#include <mach/vm_region.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <poll.h>
#include <pthread.h>
#include <sys/uio.h>
#include <sys/statvfs.h>
#include <unistd.h>

static int check_file_fragments(int directory) {
    const size_t page = (size_t)getpagesize();
    int file = openat(directory, "mapped", O_CREAT | O_EXCL | O_RDWR, 0600);
    if (file < 0 || ftruncate(file, 4 * page) ||
        pwrite(file, "l", 1, page) != 1 || pwrite(file, "r", 1, 3 * page) != 1)
        return 86;
    char *mapped = mmap(NULL, 3 * page, PROT_READ, MAP_PRIVATE, file, page);
    if (mapped == MAP_FAILED || mapped[0] != 'l' || mapped[2 * page] != 'r' ||
        munmap(mapped + page, page))
        return 87;
    if (mprotect(mapped + page, page, PROT_READ) != -1 || errno != ENOMEM ||
        mprotect(mapped, page, PROT_READ | PROT_WRITE) || mapped[0] != 'l' || mapped[2 * page] != 'r')
        return 88;

    mach_vm_address_t address = (mach_vm_address_t)(uintptr_t)(mapped + 2 * page);
    mach_vm_size_t bytes;
    natural_t depth = 0;
    vm_region_submap_short_info_data_64_t info;
    mach_msg_type_number_t count = VM_REGION_SUBMAP_SHORT_INFO_COUNT_64;
    if (mach_vm_region_recurse(mach_task_self(), &address, &bytes, &depth,
                               (vm_region_recurse_info_t)&info, &count) ||
        address != (uintptr_t)(mapped + 2 * page) || bytes != page || info.offset != 3 * page ||
        info.protection != VM_PROT_READ)
        return 89;
    if (munmap(mapped, page) || munmap(mapped + 2 * page, page) || close(file) ||
        unlinkat(directory, "mapped", 0))
        return 90;
    return 0;
}

static void *check_thread_directory(void *ignored) {
    (void)ignored;
    char path[1024];
    int directory = open("thread-dir", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    if (directory < 0 || pthread_fchdir_np(directory) || close(directory))
        return (void *)1;
    int fd = open("thread-file", O_CREAT | O_EXCL | O_WRONLY, 0600);
    if (fd < 0 || close(fd) || !getcwd(path, sizeof(path)) || !strstr(path, "/thread-dir"))
        return (void *)1;
    if (pthread_chdir_np("..") || access("source", R_OK) || pthread_fchdir_np(-1))
        return (void *)1;
    if (pthread_fchdir_np(-1) != -1 || errno != EBADF)
        return (void *)1;
    return NULL;
}

int main(void) {
    char temporary[] = "mine-filesystem-XXXXXX";
    char *original = getcwd(NULL, 0);
    if (!original || !mkdtemp(temporary) || chdir(temporary))
        return 1;
    int directory = open(".", O_RDONLY | O_DIRECTORY | O_CLOEXEC);
    int source = openat(directory, "source", O_CREAT | O_EXCL | O_RDWR, 0600);
    if (directory < 0 || source < 0 || !(fcntl(directory, F_GETFD) & FD_CLOEXEC) ||
        (fcntl(source, F_GETFL) & O_ACCMODE) != O_RDWR || write(source, "0123456789", 10) != 10)
        return 2;
    pthread_t thread;
    void *threadResult;
    if (mkdir("thread-dir", 0700) || pthread_create(&thread, NULL, check_thread_directory, NULL) ||
        pthread_join(thread, &threadResult) || threadResult ||
        access("thread-file", F_OK) != -1 || errno != ENOENT ||
        unlink("thread-dir/thread-file") || rmdir("thread-dir"))
        return 93;
    int exclusive = openat(directory, "source", O_WRONLY | O_EXLOCK | O_CLOEXEC);
    if (exclusive < 0 || !(fcntl(exclusive, F_GETFD) & FD_CLOEXEC) ||
        openat(directory, "source", O_RDONLY | O_SHLOCK | O_NONBLOCK) != -1 ||
        errno != EWOULDBLOCK || close(exclusive))
        return 91;
    int sharedLock = openat(directory, "source", O_RDONLY | O_SHLOCK);
    int secondLock = openat(directory, "source", O_RDONLY | O_SHLOCK | O_NONBLOCK);
    if (sharedLock < 0 || secondLock < 0 ||
        openat(directory, "source", O_WRONLY | O_EXLOCK | O_NONBLOCK) != -1 ||
        errno != EWOULDBLOCK || close(secondLock) || close(sharedLock))
        return 92;
    char *private = mmap(NULL, 10, PROT_READ | PROT_WRITE, MAP_PRIVATE, source, 0);
    char *shared = mmap(NULL, 10, PROT_READ | PROT_WRITE, MAP_SHARED, source, 0);
    if (private == MAP_FAILED || shared == MAP_FAILED || memcmp(private, "0123456789", 10))
        return 80;
    private[0] = 'p';
    shared[1] = 's';
    char persisted[2];
    if (pread(source, persisted, 2, 0) != 2 || memcmp(persisted, "0s", 2)) return 81;
    shared[1] = '1';
    if (munmap(private, 10) || munmap(shared, 10) ||
        mmap(NULL, 4096, PROT_READ, MAP_PRIVATE, -1, 0) != MAP_FAILED || errno != EBADF)
        return 82;
    int fragments = check_file_fragments(directory);
    if (fragments) return fragments;
    struct statfs fs;
    struct pollfd readiness = {source, POLLIN, 0};
    if (fstatfs(source, &fs) || !fs.f_bsize || !fs.f_blocks || !fs.f_mntonname[0] ||
        poll(&readiness, 1, 0) != 1 || !(readiness.revents & POLLIN)) return 83;
    struct iovec iov[2] = {{persisted, 1}, {persisted + 1, 1}};
    if (lseek(source, 0, SEEK_SET) != 0 || readv(source, iov, 2) != 2 ||
        memcmp(persisted,"01",2)) return 84;
    struct stat info = {0}, alias = {0};
    if (fstat(source, &info) || !S_ISREG(info.st_mode) || info.st_size != 10 ||
        (info.st_mode & 0777) != 0600 || info.st_nlink != 1 || stat("source", &alias) ||
        info.st_ino != alias.st_ino || info.st_dev != alias.st_dev)
        return 3;
    if (link("source", "hard") || symlink("source", "symbolic") || lstat("symbolic", &alias) ||
        !S_ISLNK(alias.st_mode) || alias.st_size != 6 || stat("symbolic", &alias) ||
        alias.st_ino != info.st_ino || alias.st_nlink != 2)
        return 4;
    if (open("symbolic", O_RDONLY | O_NOFOLLOW) != -1 || errno != ELOOP)
        return 5;
    if (lchmod("source",0644) || stat("source",&alias) || (alias.st_mode&0777)!=0644 ||
        lchmod("symbolic",0600)!=-1 || errno!=ENOTSUP || stat("source",&alias) || (alias.st_mode&0777)!=0644 ||
        chmod("source",0600))return 85;
    char text[32] = {0};
    if (readlink("symbolic", text, sizeof(text)) != 6 || strcmp(text, "source"))
        return 6;
    struct timespec times[2] = {{0, UTIME_OMIT}, {1700000000, 123456789}};
    if (futimens(source, times) || fstat(source, &alias) ||
        alias.st_mtimespec.tv_sec != 1700000000 || alias.st_mtimespec.tv_nsec != 123456789 ||
        alias.st_atimespec.tv_sec != info.st_atimespec.tv_sec ||
        alias.st_atimespec.tv_nsec != info.st_atimespec.tv_nsec || fchmod(source, 0640))
        return 7;
    int destination = open("destination", O_CREAT | O_RDWR, 0600);
    if (destination < 0 || write(destination, "abcdefghijklmnopqrst", 20) != 20 ||
        lseek(destination, 2, SEEK_SET) != 2 || lseek(source, 3, SEEK_SET) != 3)
        return 8;
    copyfile_state_t copy = copyfile_state_alloc();
    off_t copied = -1;
    const char attribute[] = "org.mine.copyfile-check";
    if (!copy || copyfile("source", NULL, copy, COPYFILE_CHECK | COPYFILE_ALL) != 0 ||
        fsetxattr(source, attribute, "test", 4, 0, 0) ||
        copyfile("source", NULL, copy, COPYFILE_CHECK | COPYFILE_XATTR) != COPYFILE_XATTR ||
        copyfile("symbolic", NULL, copy, COPYFILE_CHECK | COPYFILE_XATTR) != COPYFILE_XATTR ||
        copyfile("symbolic", NULL, copy, COPYFILE_CHECK | COPYFILE_XATTR | COPYFILE_NOFOLLOW_SRC) != 0 ||
        fremovexattr(source, attribute, 0) ||
        fcopyfile(source, destination, copy, COPYFILE_CHECK | COPYFILE_XATTR) != -1 || errno != EINVAL)
        return 86;
    if (!copy || fcopyfile(source, destination, copy, COPYFILE_DATA) ||
        copyfile_state_get(copy, COPYFILE_STATE_COPIED, &copied) || copied != 7 ||
        fstat(destination, &alias) || alias.st_size != 9 || lseek(destination, 0, SEEK_SET))
        return 9;
    memset(text, 0, sizeof(text));
    if (read(destination, text, 32) != 9 || strcmp(text, "ab3456789") ||
        copyfile_state_free(copy) || ftruncate(destination, 4) || fsync(destination) ||
        close(destination))
        return 10;
    char *canonical = realpath("./symbolic", NULL);
    if (!canonical || strcmp(strrchr(canonical, '/') + 1, "source"))
        return 11;
    free(canonical);
    DIR *entries = opendir(".");
    if (!entries || dirfd(entries) < 0)
        return 12;
    int found = 0;
    long saved_position = -1;
    char saved_name[1024] = {0};
    for (struct dirent *entry; (entry = readdir(entries));) {
        if (strlen(entry->d_name) != entry->d_namlen || entry->d_reclen < 22 + entry->d_namlen)
            return 13;
        if (!strcmp(entry->d_name, "source")) {
            if (entry->d_ino != info.st_ino || entry->d_type != DT_REG)
                return 14;
            found |= 1;
        }
        if (!strcmp(entry->d_name, "symbolic")) {
            if (entry->d_type != DT_LNK)
                return 15;
            found |= 2;
        }
        if (saved_position == -1) {
            saved_position = telldir(entries);
        } else if (!*saved_name) {
            strcpy(saved_name, entry->d_name);
        }
    }
    if (found != 3 || saved_position == -1)
        return 16;
    seekdir(entries, saved_position);
    struct dirent *entry = readdir(entries);
    if (!entry || strcmp(entry->d_name, saved_name))
        return 17;
    rewinddir(entries);
    errno = 73;
    struct dirent owned, *result;
    if (readdir_r(entries, &owned, &result) || result != &owned || errno != 73 || closedir(entries))
        return 18;
    struct statvfs space;
    if (statvfs(".", &space) || !space.f_bsize || !space.f_frsize ||
        space.f_blocks < space.f_bfree || space.f_namemax < 255 ||
        pathconf(".", _PC_PATH_MAX) < 1024)
        return 19;
    if (mkdirat(directory, "sub", 0700) || fstatat(directory, "sub", &alias, 0) ||
        !S_ISDIR(alias.st_mode) || unlinkat(directory, "sub", AT_REMOVEDIR) ||
        rename("destination", "renamed") || access("renamed", R_OK))
        return 20;
    if (stat("absent", &alias) != -1 || errno != ENOENT || open(".", 0x40000000) != -1 ||
        errno != EINVAL)
        return 21;
    if (unlink("source") || unlink("symbolic") || unlink("hard") || unlink("renamed") ||
        close(source) || close(directory) || chdir(original) || rmdir(temporary))
        return 22;
    free(original);
    puts("filesystem:inode64 flags links directory times copy-offsets cleanup");
    return 0;
}
