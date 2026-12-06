/* SPDX-License-Identifier: MIT */
#pragma once
#include <stddef.h>
struct dirent;
struct stat;
struct mine_glob {
    size_t gl_pathc;
    int gl_matchc;
    size_t gl_offs;
    int gl_flags;
    char **gl_pathv;
    union {
        int (*gl_errfunc)(const char *, int);
#if defined(__BLOCKS__)
        int (^gl_errblk)(const char *, int);
#endif
    };
    void (*gl_closedir)(void *);
    struct dirent *(*gl_readdir)(void *);
    void *(*gl_opendir)(const char *);
    int (*gl_lstat)(const char *, struct stat *);
    int (*gl_stat)(const char *, struct stat *);
};
