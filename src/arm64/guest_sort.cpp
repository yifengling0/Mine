/* SPDX-License-Identifier: MIT */
#include <stdlib.h>
#include "src/stdlib/qsort_util.h"

extern "C" __attribute__((visibility("default"))) void qsort_r(
    void *base, size_t count, size_t size, void *context,
    int (*compare)(void *, const void *, const void *)) {
    LIBC_NAMESPACE::internal::unstable_sort(
        base, count, size, [compare, context](const void *left, const void *right) {
            return compare(context, left, right) < 0;
        });
}

extern "C" __attribute__((visibility("default"))) void qsort_b(
    void *base, size_t count, size_t size, int (^compare)(const void *, const void *)) {
    LIBC_NAMESPACE::internal::unstable_sort(
        base, count, size, [compare](const void *left, const void *right) {
            return compare(left, right) < 0;
        });
}
