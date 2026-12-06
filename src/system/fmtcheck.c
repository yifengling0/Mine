/* SPDX-License-Identifier: MIT */
#include <stdio.h>

extern const char *__fmtcheck(const char *, const char *);

const char *fmtcheck(const char *proposed, const char *fallback)
{
    return __fmtcheck(proposed, fallback);
}
