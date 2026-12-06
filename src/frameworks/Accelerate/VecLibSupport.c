/* SPDX-License-Identifier: MIT */
#include <stdio.h>
#include <stdlib.h>

/* The numerical libraries do not initialize the f2c Fortran I/O subsystem. */
_Noreturn void sig_die(const char *message, int fatal) {
    fputs(message, stderr);
    fputc('\n', stderr);
    fflush(stderr);
    if (fatal) abort();
    exit(1);
}
