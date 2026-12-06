/* SPDX-License-Identifier: MIT */
#pragma once
#include <sys/cdefs.h>

struct termios;
struct winsize;
__BEGIN_DECLS
int openpty(int *, int *, char *, struct termios *, struct winsize *);
__END_DECLS
