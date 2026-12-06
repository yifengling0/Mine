/* SPDX-License-Identifier: MIT -- Additional libSystem.B.dylib POSIX/Mach/Crypto/Atomic compat for Office 16.55. */
#include <CommonCrypto/CommonCryptor.h>
#include <CommonCrypto/CommonDigest.h>
#include <os/lock.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <sched.h>
#include <sys/time.h>
#include <sys/stat.h>

/* ---------------- CommonCryptor helpers ---------------- */
CCCryptorStatus CCCryptorCreate(CCOperation op, CCAlgorithm alg, CCOptions options,
                                const void *key, size_t keyLength, const void *iv,
                                CCCryptorRef *cryptorRef) {
    CCMode mode = (options & kCCOptionECBMode) ? kCCModeECB : kCCModeCBC;
    CCPadding pad = (options & kCCOptionPKCS7Padding) ? ccPKCS7Padding : ccNoPadding;
    return CCCryptorCreateWithMode(op, mode, alg, pad, iv, key, keyLength, NULL, 0, 0, 0, cryptorRef);
}

size_t CCCryptorGetOutputLength(CCCryptorRef cryptorRef, size_t inputLength, bool final) {
    (void)cryptorRef;
    return final ? (inputLength + 16) : inputLength;
}

/* ---------------- RFC 1319 MD2 ---------------- */
typedef struct {
    unsigned num;
    unsigned char data[16];
    uint32_t cksm[16];
    uint32_t state[16];
} MineMD2Ctx;

static const unsigned char md2_s[256] = {
    41, 46, 67, 201, 162, 216, 124, 1, 61, 54, 84, 161, 236, 240, 6, 19,
    98, 167, 5, 243, 192, 199, 115, 140, 152, 147, 43, 217, 188, 76, 130, 202,
    30, 155, 87, 60, 253, 212, 224, 22, 103, 66, 111, 24, 138, 23, 229, 18,
    190, 78, 196, 214, 218, 158, 222, 73, 160, 251, 245, 142, 187, 47, 238, 122,
    169, 104, 121, 145, 21, 178, 7, 63, 148, 194, 16, 137, 11, 34, 95, 33,
    128, 127, 93, 154, 90, 144, 50, 39, 53, 62, 204, 231, 191, 247, 151, 3,
    255, 25, 48, 179, 72, 165, 181, 209, 215, 94, 146, 42, 172, 86, 170, 198,
    79, 184, 56, 210, 150, 164, 125, 182, 118, 252, 107, 226, 156, 116, 4, 241,
    69, 157, 112, 89, 100, 113, 135, 32, 134, 91, 207, 101, 230, 45, 168, 2,
    27, 96, 37, 173, 174, 176, 185, 246, 28, 70, 97, 105, 52, 64, 126, 15,
    85, 71, 163, 35, 221, 81, 175, 58, 195, 92, 249, 206, 186, 197, 234, 38,
    44, 83, 13, 110, 133, 40, 132, 9, 211, 223, 205, 244, 65, 129, 77, 82,
    106, 220, 55, 200, 108, 193, 171, 250, 36, 225, 123, 8, 12, 189, 177, 74,
    120, 136, 149, 139, 227, 99, 232, 109, 233, 203, 213, 254, 59, 0, 29, 57,
    242, 239, 183, 14, 102, 88, 208, 228, 166, 119, 114, 248, 235, 117, 75, 10,
    49, 68, 80, 180, 143, 237, 31, 26, 219, 153, 141, 51, 159, 17, 131, 20
};

static void md2_block(MineMD2Ctx *c, const unsigned char block[16]) {
    unsigned char x[48];
    unsigned char l = (unsigned char)c->cksm[15];
    for (int i = 0; i < 16; ++i) {
        x[i] = (unsigned char)c->state[i];
        x[i + 16] = block[i];
        x[i + 32] = x[i] ^ block[i];
        l = (unsigned char)(c->cksm[i] ^= md2_s[block[i] ^ l]);
    }
    unsigned char t = 0;
    for (int j = 0; j < 18; ++j) {
        for (int k = 0; k < 48; ++k) t = x[k] ^= md2_s[t];
        t = (unsigned char)(t + j);
    }
    for (int i = 0; i < 16; ++i) c->state[i] = x[i];
}
int CC_MD2_Init(void *raw) {
    if (!raw) return 0;
    memset(raw, 0, sizeof(MineMD2Ctx));
    return 1;
}
int CC_MD2_Update(void *raw, const void *data, CC_LONG len) {
    MineMD2Ctx *c = raw;
    if (!c || (len && !data)) return 0;
    const unsigned char *p = data;
    while (len--) {
        c->data[c->num++] = *p++;
        if (c->num == 16) { md2_block(c, c->data); c->num = 0; }
    }
    return 1;
}
int CC_MD2_Final(unsigned char *md, void *raw) {
    MineMD2Ctx *c = raw;
    if (!md || !c) return 0;
    unsigned char pad = (unsigned char)(16 - c->num);
    for (unsigned i = c->num; i < 16; ++i) c->data[i] = pad;
    md2_block(c, c->data);
    unsigned char ck[16];
    for (int i = 0; i < 16; ++i) ck[i] = (unsigned char)c->cksm[i];
    md2_block(c, ck);
    for (int i = 0; i < 16; ++i) md[i] = (unsigned char)c->state[i];
    return 1;
}

/* ---------------- RFC 1320 MD4 ---------------- */
typedef struct {
    uint32_t A, B, C, D;
    uint32_t Nl, Nh;
    uint32_t data[16];
    unsigned num;
} MineMD4Ctx;

static inline uint32_t rotl32(uint32_t x, unsigned n) { return (x << n) | (x >> (32 - n)); }
static void md4_block(MineMD4Ctx *c, const unsigned char *in) {
    uint32_t x[16];
    memcpy(x, in, 64);
    uint32_t a = c->A, b = c->B, d = c->D, cc = c->C;
    static const unsigned r1[4] = {3, 7, 11, 19};
    for (int i = 0; i < 16; ++i) {
        uint32_t f = (b & cc) | ((~b) & d);
        uint32_t t = rotl32(a + f + x[i], r1[i & 3]);
        a = d; d = cc; cc = b; b = t;
    }
    static const unsigned r2[4] = {3, 5, 9, 13};
    static const unsigned o2[16] = {0,4,8,12,1,5,9,13,2,6,10,14,3,7,11,15};
    for (int i = 0; i < 16; ++i) {
        uint32_t f = (b & cc) | (b & d) | (cc & d);
        uint32_t t = rotl32(a + f + x[o2[i]] + 0x5A827999u, r2[i & 3]);
        a = d; d = cc; cc = b; b = t;
    }
    static const unsigned r3[4] = {3, 9, 11, 15};
    static const unsigned o3[16] = {0,8,4,12,2,10,6,14,1,9,5,13,3,11,7,15};
    for (int i = 0; i < 16; ++i) {
        uint32_t f = b ^ cc ^ d;
        uint32_t t = rotl32(a + f + x[o3[i]] + 0x6ED9EBA1u, r3[i & 3]);
        a = d; d = cc; cc = b; b = t;
    }
    c->A += a; c->B += b; c->C += cc; c->D += d;
}
int CC_MD4_Init(void *raw) {
    MineMD4Ctx *c = raw;
    if (!c) return 0;
    *c = (MineMD4Ctx){.A = 0x67452301u, .B = 0xefcdab89u, .C = 0x98badcfeu, .D = 0x10325476u};
    return 1;
}
int CC_MD4_Update(void *raw, const void *data, CC_LONG len) {
    MineMD4Ctx *c = raw;
    if (!c || (len && !data)) return 0;
    const unsigned char *p = data;
    unsigned char *buf = (unsigned char *)c->data;
    uint64_t bits = ((uint64_t)c->Nh << 32) | c->Nl;
    while (len--) {
        buf[c->num++] = *p++;
        if (c->num == 64) { md4_block(c, buf); bits += 512; c->num = 0; }
    }
    c->Nl = (uint32_t)bits; c->Nh = (uint32_t)(bits >> 32);
    return 1;
}
int CC_MD4_Final(unsigned char *md, void *raw) {
    MineMD4Ctx *c = raw;
    if (!md || !c) return 0;
    MineMD4Ctx fin = *c;
    unsigned char *buf = (unsigned char *)fin.data;
    uint64_t bits = (((uint64_t)fin.Nh << 32) | fin.Nl) + (uint64_t)fin.num * 8;
    buf[fin.num++] = 0x80;
    if (fin.num > 56) { memset(buf + fin.num, 0, 64 - fin.num); md4_block(&fin, buf); fin.num = 0; }
    memset(buf + fin.num, 0, 56 - fin.num);
    memcpy(buf + 56, &bits, 8);
    md4_block(&fin, buf);
    uint32_t out[4] = {fin.A, fin.B, fin.C, fin.D};
    memcpy(md, out, 16);
    return 1;
}

/* ---------------- OSAtomic 64-bit & OSSpinLock ---------------- */
int64_t OSAtomicAdd64Barrier(int64_t amount, volatile int64_t *value) {
    return __atomic_add_fetch(value, amount, __ATOMIC_SEQ_CST);
}
int64_t OSAtomicIncrement64Barrier(volatile int64_t *value) {
    return __atomic_add_fetch(value, 1, __ATOMIC_SEQ_CST);
}
int64_t OSAtomicDecrement64Barrier(volatile int64_t *value) {
    return __atomic_add_fetch(value, -1, __ATOMIC_SEQ_CST);
}
bool OSAtomicCompareAndSwap64Barrier(int64_t oldValue, int64_t newValue, volatile int64_t *theValue) {
    return __atomic_compare_exchange_n(theValue, &oldValue, newValue, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
}
bool OSAtomicCompareAndSwapPtrBarrier(void *oldValue, void *newValue, void *volatile *theValue) {
    return __atomic_compare_exchange_n(theValue, &oldValue, newValue, false, __ATOMIC_SEQ_CST, __ATOMIC_SEQ_CST);
}

typedef int32_t OSSpinLock;
void OSSpinLockLock(volatile OSSpinLock *lock) {
    os_unfair_lock_lock((os_unfair_lock_t)(uintptr_t)lock);
}
bool OSSpinLockTry(volatile OSSpinLock *lock) {
    return os_unfair_lock_trylock((os_unfair_lock_t)(uintptr_t)lock);
}
void OSSpinLockUnlock(volatile OSSpinLock *lock) {
    os_unfair_lock_unlock((os_unfair_lock_t)(uintptr_t)lock);
}

/* ---------------- Fortify / malloc fork / DNSService / Misc POSIX ---------------- */
void _malloc_fork_prepare(void) {}
void _malloc_fork_parent(void) {}

int32_t DNSServiceSetDispatchQueue(void *service, void *queue) {
    (void)service; (void)queue;
    return 0;
}

char *basename(char *path) {
    static char buf[4096];
    if (!path || !*path) { strcpy(buf, "."); return buf; }
    size_t len = strlen(path);
    while (len > 1 && path[len - 1] == '/') --len;
    if (len == 1 && path[0] == '/') { strcpy(buf, "/"); return buf; }
    size_t start = len;
    while (start > 0 && path[start - 1] != '/') --start;
    size_t out = len - start;
    if (out >= sizeof(buf)) out = sizeof(buf) - 1;
    memcpy(buf, path + start, out);
    buf[out] = '\0';
    return buf;
}

void *bsearch_b(const void *key, const void *base, size_t nel, size_t width,
                int (^compar)(const void *, const void *)) {
    if (!compar || !base || !nel || !width) return NULL;
    size_t lo = 0, hi = nel;
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        const void *elem = (const char *)base + mid * width;
        int cmp = compar(key, elem);
        if (cmp == 0) return (void *)elem;
        if (cmp < 0) hi = mid;
        else lo = mid + 1;
    }
    return NULL;
}

typedef struct { unsigned int tv_sec; int tv_nsec; } mine_mach_timespec_t;
int host_get_clock_service(uint32_t host, int clock_id, uint32_t *clock_serv) {
    (void)host;
    if (clock_serv) *clock_serv = (uint32_t)(clock_id + 1);
    return 0;
}
int clock_get_time(uint32_t clock_serv, mine_mach_timespec_t *cur_time) {
    if (!cur_time) return 4; /* KERN_INVALID_ARGUMENT */
    struct timespec ts = {0, 0};
    int cid = (clock_serv == 2) ? CLOCK_MONOTONIC : CLOCK_REALTIME;
    clock_gettime(cid, &ts);
    cur_time->tv_sec = (unsigned int)ts.tv_sec;
    cur_time->tv_nsec = (int)ts.tv_nsec;
    return 0;
}

int exchangedata(const char *path1, const char *path2, unsigned int options) {
    (void)options;
    if (!path1 || !path2) { errno = EINVAL; return -1; }
    char tmp[4096];
    snprintf(tmp, sizeof(tmp), "%s.mine_xchg.%d", path1, (int)getpid());
    if (rename(path1, tmp) != 0) return -1;
    if (rename(path2, path1) != 0) { rename(tmp, path1); return -1; }
    if (rename(tmp, path2) != 0) return -1;
    return 0;
}

int fchflags(int fd, uint32_t flags) { (void)fd; (void)flags; return 0; }

char *fcvt(double value, int ndigit, int *decpt, int *sign) {
    static char out[128];
    if (sign) *sign = value < 0 ? 1 : 0;
    if (value < 0) value = -value;
    if (ndigit < 0) ndigit = 0;
    if (ndigit > 30) ndigit = 30;
    char tmp[128];
    snprintf(tmp, sizeof(tmp), "%.*f", ndigit, value);
    char *dot = strchr(tmp, '.');
    int dp = dot ? (int)(dot - tmp) : (int)strlen(tmp);
    char *dst = out;
    for (char *p = tmp; *p && (size_t)(dst - out) < sizeof(out) - 1; ++p) {
        if (*p != '.') *dst++ = *p;
    }
    *dst = '\0';
    if (decpt) *decpt = dp;
    return out;
}

char *gcvt(double number, int ndigit, char *buf) {
    if (!buf) return NULL;
    if (ndigit < 1) ndigit = 1;
    if (ndigit > 32) ndigit = 32;
    snprintf(buf, 64, "%.*g", ndigit, number);
    return buf;
}

struct mine_timeb { long time; unsigned short millitm; short timezone; short dstflag; };
int ftime(struct mine_timeb *tp) {
    if (!tp) { errno = EFAULT; return -1; }
    struct timeval tv;
    gettimeofday(&tv, NULL);
    tp->time = tv.tv_sec;
    tp->millitm = (unsigned short)(tv.tv_usec / 1000);
    tp->timezone = 0;
    tp->dstflag = 0;
    return 0;
}

int getdtablesize(void) { return 1024; }
int iswascii(int wc) { return (wc >= 0 && wc <= 0x7f) ? 1 : 0; }

void mach_error(const char *str, int error_value) {
    fprintf(stderr, "%s: mach error %d\n", str ? str : "", error_value);
}

extern int mach_msg(void *msg, int option, uint32_t send_size, uint32_t rcv_size,
                    uint32_t rcv_name, uint32_t timeout, uint32_t notify);
int mach_msg_overwrite(void *msg, int option, uint32_t send_size, uint32_t rcv_size,
                       uint32_t rcv_name, uint32_t timeout, uint32_t notify,
                       void *rcv_msg, uint32_t rcv_limit) {
    (void)rcv_msg; (void)rcv_limit;
    return mach_msg(msg, option, send_size, rcv_size, rcv_name, timeout, notify);
}

int mach_vm_page_query(uint32_t target_map, uint64_t offset, int *disposition, int *ref_count) {
    (void)target_map; (void)offset;
    if (disposition) *disposition = 1;
    if (ref_count) *ref_count = 1;
    return 0;
}

int vm_read(uint32_t target_task, uintptr_t address, size_t size, uintptr_t *data, uint32_t *dataCnt) {
    (void)target_task;
    void *copy = malloc(size ? size : 1);
    if (!copy) return 3; /* KERN_RESOURCE_SHORTAGE */
    if (size && address) memcpy(copy, (const void *)address, size);
    if (data) *data = (uintptr_t)copy;
    if (dataCnt) *dataCnt = (uint32_t)size;
    return 0;
}

void pthread_yield_np(void) { sched_yield(); }

int shm_open(const char *name, int oflag, ...) {
    mode_t mode = 0600;
    if (oflag & O_CREAT) {
        va_list ap;
        va_start(ap, oflag);
        mode = (mode_t)va_arg(ap, int);
        va_end(ap);
    }
    if (!name || !*name) { errno = EINVAL; return -1; }
    char path[512];
    while (*name == '/') ++name;
    snprintf(path, sizeof(path), "/tmp/.mine_shm_%s", name);
    for (char *p = path + 15; *p; ++p) if (*p == '/') *p = '_';
    return open(path, oflag, mode);
}

int shm_unlink(const char *name) {
    if (!name || !*name) { errno = EINVAL; return -1; }
    char path[512];
    while (*name == '/') ++name;
    snprintf(path, sizeof(path), "/tmp/.mine_shm_%s", name);
    for (char *p = path + 15; *p; ++p) if (*p == '/') *p = '_';
    return unlink(path);
}

#ifdef __aarch64__
extern void mine_host_arm64_icache_invalidate(void *, size_t);
#endif

void sys_icache_invalidate(void *start, size_t len) {
    if (!start || !len) return;
#ifdef __aarch64__
    mine_host_arm64_icache_invalidate(start, len);
#else
    __builtin___clear_cache((char *)start, (char *)start + len);
#endif
}

void __clear_cache(void *start, void *end) {
    uintptr_t first = (uintptr_t)start, last = (uintptr_t)end;
    if (last > first) sys_icache_invalidate(start, last - first);
}

int thread_set_state(uint32_t target_act, int flavor, void *new_state, uint32_t new_stateCnt) {
    (void)target_act; (void)flavor; (void)new_state; (void)new_stateCnt;
    return 46; /* KERN_NOT_SUPPORTED */
}
