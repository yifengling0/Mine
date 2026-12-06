/* SPDX-License-Identifier: MIT -- x86_64 Darwin types. */
#ifndef MINE_SYS_TYPES_H
#define MINE_SYS_TYPES_H
#include <mine/system.h>
#include <stdint.h>
typedef int pid_t;
/* Darwin id_t is defined only as an integer type; idtype_t lives in
 * <sys/wait.h>. waitid's selector argument uses this type. */
typedef unsigned int id_t;
typedef unsigned int uid_t, gid_t;
typedef unsigned short mode_t;
typedef long long off_t;
typedef unsigned long long ino_t;
typedef int dev_t;
typedef long long blkcnt_t;
typedef int blksize_t;
typedef unsigned short nlink_t;
typedef unsigned char u_char;
typedef uint32_t u_int32_t;
#endif
