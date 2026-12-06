// SPDX-License-Identifier: MIT
#pragma once
#include "file_abi.hpp"
#include "sockets.hpp"
#include "../../sdk/include/mine/file_abi.h"
#include <cerrno>
#include <cstddef>
#include <cstdio>
#include <fcntl.h>
#include <limits.h>
#include <linux/stat.h>
#include <sys/syscall.h>

namespace mine {
template <typename Operations>
int file_control(int fd, int command, uintptr_t argument, const Operations &ops) {
    switch (command) {
    case 0:
        return ops.checked(ops.duplicate(fd, F_DUPFD, static_cast<int>(argument)));
    case 1:
        return ops.checked(socket_aware_getfd(fd));
    case 2:
        return ops.checked(socket_aware_setfd(fd, static_cast<int>(argument)));
    case 3: {
        int flags = int(ops.call(SYS_fcntl, fd, F_GETFL, 0, 0, 0, 0));
        if (flags == -1)
            return ops.fail();
        return darwin_open_flags(flags);
    }
    case 4: {
        int flags = ops.openFlags(static_cast<int>(argument));
        return flags == -1 ? -1 : ops.checked(int(ops.call(SYS_fcntl, fd, F_SETFL, flags, 0, 0, 0)));
    }
    case 7:
    case 8:
    case 9: {
        if(!argument)return ops.fail(EFAULT);
        static_assert(sizeof(mine_flock64)==24 && offsetof(mine_flock64,type)==20);
        auto *guest=reinterpret_cast<mine_flock64 *>(argument);
        struct flock lock{};
        if(guest->type==1)lock.l_type=F_RDLCK;
        else if(guest->type==2)lock.l_type=F_UNLCK;
        else if(guest->type==3)lock.l_type=F_WRLCK;
        else return ops.fail(EINVAL);
        lock.l_whence=guest->whence;lock.l_start=guest->start;
        lock.l_len=guest->length;lock.l_pid=guest->pid;
        int result=int(ops.call(SYS_fcntl,fd,command==7?F_GETLK:command==8?F_SETLK:F_SETLKW,
            reinterpret_cast<long>(&lock),0,0,0));
        if(result<0)return ops.fail();
        if(command==7){
            mine_flock64 value{lock.l_start,lock.l_len,lock.l_pid,
                static_cast<int16_t>(lock.l_type==F_RDLCK?1:lock.l_type==F_UNLCK?2:3),lock.l_whence};
            *guest=value;
        }
        return result;
    }
    case 44:
    case 45:
    case 48:
        return ops.call(SYS_fcntl, fd, F_GETFD, 0, 0, 0, 0) < 0 ? ops.fail() : 0;
    case 51:
        return ops.checked(int(ops.call(SYS_fsync, fd, 0, 0, 0, 0, 0)));
    case 67:
        return ops.checked(ops.duplicate(fd, F_DUPFD_CLOEXEC, static_cast<int>(argument)));
    case 85:
        return ops.checked(int(ops.call(SYS_fdatasync, fd, 0, 0, 0, 0, 0)));
    case 50: {
        if (!argument)return ops.fail(EFAULT);
        if (ops.call(SYS_fcntl,fd,F_GETFD,0,0,0,0)<0)return ops.fail();
        char link[64],native[PATH_MAX+1];
        std::snprintf(link,sizeof(link),"/proc/self/fd/%d",fd);
        ssize_t length=ops.readLink(link,native,PATH_MAX);
        if (length<0)return ops.fail();
        if (length==PATH_MAX)return ops.fail(ENAMETOOLONG);
        native[length]=0;
        if (native[0]!='/')return ops.fail(EBADF);
        struct statx descriptor{},named{};
        if (ops.stat(fd,"",AT_EMPTY_PATH,STATX_INO|STATX_NLINK,&descriptor)<0)return ops.fail();
        if (!descriptor.stx_nlink || ops.stat(AT_FDCWD,native,AT_SYMLINK_NOFOLLOW,STATX_INO,&named)<0 ||
            descriptor.stx_ino!=named.stx_ino || descriptor.stx_dev_major!=named.stx_dev_major ||
            descriptor.stx_dev_minor!=named.stx_dev_minor)return ops.fail(ENOENT);
        auto path=ops.logicalPath(native);
        constexpr size_t guestPathMax=1024;
        if (path.size()>=guestPathMax)return ops.fail(ENAMETOOLONG);
        const size_t bytes=path.size()+1;
        return ops.writePath(path, argument, bytes);
    }
    default:
        return ops.fail(EINVAL);
    }
}
} // namespace mine
