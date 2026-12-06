/* SPDX-License-Identifier: MIT -- Accelerate vImage & vBigNum routines for Office 16.55. */
#include <stdint.h>
#include <stddef.h>
#include <string.h>

typedef struct {
    void *data;
    unsigned long height;
    unsigned long width;
    size_t rowBytes;
} MineVImageBuffer;

long vImageUnpremultiplyData_RGBA8888(const MineVImageBuffer *src, const MineVImageBuffer *dest, uint32_t flags) {
    (void)flags;
    if (!src || !dest || !src->data || !dest->data) return -21776;
    unsigned long h = src->height < dest->height ? src->height : dest->height;
    unsigned long w = src->width < dest->width ? src->width : dest->width;
    for (unsigned long y = 0; y < h; ++y) {
        const uint8_t *s = (const uint8_t *)src->data + y * src->rowBytes;
        uint8_t *d = (uint8_t *)dest->data + y * dest->rowBytes;
        for (unsigned long x = 0; x < w; ++x) {
            uint8_t a = s[3];
            if (a == 0) {
                d[0] = d[1] = d[2] = d[3] = 0;
            } else if (a == 255) {
                d[0] = s[0]; d[1] = s[1]; d[2] = s[2]; d[3] = 255;
            } else {
                for (int c = 0; c < 3; ++c) {
                    unsigned v = ((unsigned)s[c] * 255u + a / 2u) / a;
                    d[c] = v > 255u ? 255u : (uint8_t)v;
                }
                d[3] = a;
            }
            s += 4; d += 4;
        }
    }
    return 0;
}

long vImageBoxConvolve_ARGB8888(const MineVImageBuffer *src, const MineVImageBuffer *dest, void *tempBuffer,
                                unsigned long srcOffsetToROI_X, unsigned long srcOffsetToROI_Y,
                                uint32_t kernel_height, uint32_t kernel_width,
                                const uint8_t backgroundColor[4], uint32_t flags) {
    (void)tempBuffer; (void)backgroundColor;
    if (flags & 0x4u) return 0; /* kvImageGetTempBufferSize */
    if (!src || !dest || !src->data || !dest->data) return -21776;
    int rx = (int)(kernel_width / 2), ry = (int)(kernel_height / 2);
    unsigned long h = dest->height, w = dest->width;
    for (unsigned long y = 0; y < h; ++y) {
        uint8_t *dstRow = (uint8_t *)dest->data + y * dest->rowBytes;
        for (unsigned long x = 0; x < w; ++x) {
            uint32_t sum[4] = {0, 0, 0, 0}, cnt = 0;
            long cy = (long)(y + srcOffsetToROI_Y), cx = (long)(x + srcOffsetToROI_X);
            for (int dy = -ry; dy <= ry; ++dy) {
                long sy = cy + dy;
                if (sy < 0) sy = 0;
                if (sy >= (long)src->height) sy = (long)src->height - 1;
                const uint8_t *sr = (const uint8_t *)src->data + (unsigned long)sy * src->rowBytes;
                for (int dx = -rx; dx <= rx; ++dx) {
                    long sx = cx + dx;
                    if (sx < 0) sx = 0;
                    if (sx >= (long)src->width) sx = (long)src->width - 1;
                    const uint8_t *p = sr + (unsigned long)sx * 4;
                    sum[0] += p[0]; sum[1] += p[1]; sum[2] += p[2]; sum[3] += p[3];
                    cnt++;
                }
            }
            for (int c = 0; c < 4; ++c) dstRow[x * 4 + c] = (uint8_t)(cnt ? sum[c] / cnt : 0);
        }
    }
    return 0;
}

long vImageDilate_ARGBFFFF(const MineVImageBuffer *src, const MineVImageBuffer *dest,
                           unsigned long srcOffsetToROI_X, unsigned long srcOffsetToROI_Y,
                           const float *kernel, unsigned long kernel_height, unsigned long kernel_width,
                           uint32_t flags) {
    (void)kernel; (void)kernel_height; (void)kernel_width; (void)flags;
    if (!src || !dest || !src->data || !dest->data) return -21776;
    unsigned long h = dest->height, w = dest->width;
    for (unsigned long y = 0; y < h; ++y) {
        unsigned long sy = y + srcOffsetToROI_Y;
        if (sy >= src->height) sy = src->height - 1;
        const float *sr = (const float *)((const uint8_t *)src->data + sy * src->rowBytes);
        float *dr = (float *)((uint8_t *)dest->data + y * dest->rowBytes);
        for (unsigned long x = 0; x < w; ++x) {
            unsigned long sx = x + srcOffsetToROI_X;
            if (sx >= src->width) sx = src->width - 1;
            memcpy(dr + x * 4, sr + sx * 4, 4 * sizeof(float));
        }
    }
    return 0;
}

/* vBigNum little-endian uint32[4] (128-bit) and uint32[8] (256-bit) arithmetic. */
typedef struct { uint32_t v[4]; } MineVU128;
typedef struct { uint32_t v[8]; } MineVU256;

void vU128FullMultiply(const MineVU128 *a, const MineVU128 *b, MineVU256 *r) {
    if (!a || !b || !r) return;
    uint32_t out[8] = {0};
    for (int i = 0; i < 4; ++i) {
        uint64_t carry = 0;
        for (int j = 0; j < 4; ++j) {
            uint64_t prod = (uint64_t)a->v[i] * (uint64_t)b->v[j] + out[i + j] + carry;
            out[i + j] = (uint32_t)prod;
            carry = prod >> 32;
        }
        out[i + 4] += (uint32_t)carry;
    }
    memcpy(r->v, out, sizeof(out));
}

void vU256Add(const MineVU256 *a, const MineVU256 *b, MineVU256 *r) {
    if (!a || !b || !r) return;
    uint64_t carry = 0;
    for (int i = 0; i < 8; ++i) {
        uint64_t s = (uint64_t)a->v[i] + (uint64_t)b->v[i] + carry;
        r->v[i] = (uint32_t)s;
        carry = s >> 32;
    }
}

static int u256_cmp(const uint32_t a[8], const uint32_t b[8]) {
    for (int i = 7; i >= 0; --i) {
        if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
    }
    return 0;
}
static void u256_sub(uint32_t a[8], const uint32_t b[8]) {
    uint64_t borrow = 0;
    for (int i = 0; i < 8; ++i) {
        uint64_t ai = a[i], bi = (uint64_t)b[i] + borrow;
        a[i] = (uint32_t)(ai - bi);
        borrow = ai < bi ? 1 : 0;
    }
}
void vU256Divide(const MineVU256 *a, const MineVU256 *b, MineVU256 *qOut, MineVU256 *rOut) {
    uint32_t q[8] = {0}, rem[8] = {0};
    if (!a || !b) return;
    int zero = 1;
    for (int i = 0; i < 8; ++i) if (b->v[i]) zero = 0;
    if (!zero) {
        for (int bit = 255; bit >= 0; --bit) {
            uint32_t c = (a->v[bit / 32] >> (bit % 32)) & 1u;
            for (int i = 0; i < 8; ++i) {
                uint32_t next = rem[i] >> 31;
                rem[i] = (rem[i] << 1) | c;
                c = next;
            }
            if (u256_cmp(rem, b->v) >= 0) {
                u256_sub(rem, b->v);
                q[bit / 32] |= (1u << (bit % 32));
            }
        }
    }
    if (qOut) memcpy(qOut->v, q, sizeof(q));
    if (rOut) memcpy(rOut->v, rem, sizeof(rem));
}
