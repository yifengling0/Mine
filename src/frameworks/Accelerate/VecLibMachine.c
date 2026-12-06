/* SPDX-License-Identifier: MIT */
#include <float.h>

#define MACHINE_PARAMETERS(prefix, scalar, type) \
double prefix##lamch_(const char *query) { \
    switch (*query >= 'a' && *query <= 'z' ? *query - ('a' - 'A') : *query) { \
    case 'E': return type##_EPSILON / 2; \
    case 'S': \
    case 'U': return type##_MIN; \
    case 'B': return FLT_RADIX; \
    case 'P': return type##_EPSILON; \
    case 'N': return type##_MANT_DIG; \
    case 'R': return 1; \
    case 'M': return type##_MIN_EXP; \
    case 'L': return type##_MAX_EXP; \
    case 'O': return type##_MAX; \
    default: return 0; \
    } \
} \
double prefix##lamc3_(const scalar *left, const scalar *right) { \
    volatile scalar sum = *left + *right; \
    return sum; \
}

MACHINE_PARAMETERS(s, float, FLT)
MACHINE_PARAMETERS(d, double, DBL)
