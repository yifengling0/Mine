/* SPDX-License-Identifier: MIT -- Darwin's public AArch64 FPCR/FPSR layout. */
#include <fenv.h>
#include <math.h>

const fenv_t _FE_DFL_ENV = {0, 0};
const fenv_t _FE_DFL_DISABLE_DENORMS_ENV = {0, __fpcr_flush_to_zero};

int __fpclassifyf(float value) { return fpclassify(value); }
int __isfinited(double value) { return isfinite(value); }
int ilogbf(float value) { return ilogb(value); }

static inline uint64_t readStatus(void) {
    uint64_t value;
    __asm__ volatile("mrs %0, fpsr" : "=r"(value));
    return value;
}
static inline void writeStatus(uint64_t value) {
    __asm__ volatile("msr fpsr, %0" :: "r"(value) : "memory");
}
static inline uint64_t readControl(void) {
    uint64_t value;
    __asm__ volatile("mrs %0, fpcr" : "=r"(value));
    return value;
}
static inline void writeControl(uint64_t value) {
    __asm__ volatile("msr fpcr, %0" :: "r"(value) : "memory");
}

int feclearexcept(int excepts) {
    writeStatus(readStatus() & ~(uint64_t)(excepts & FE_ALL_EXCEPT));
    return 0;
}
int fegetexceptflag(fexcept_t *flags, int excepts) {
    *flags = readStatus() & excepts & FE_ALL_EXCEPT;
    return 0;
}
int fesetexceptflag(const fexcept_t *flags, int excepts) {
    uint64_t mask = excepts & FE_ALL_EXCEPT;
    writeStatus((readStatus() & ~mask) | (*flags & mask));
    return 0;
}
int feraiseexcept(int excepts) {
    writeStatus(readStatus() | (excepts & FE_ALL_EXCEPT));
    return 0;
}
int fetestexcept(int excepts) { return readStatus() & excepts & FE_ALL_EXCEPT; }
int fegetround(void) { return readControl() & FE_TOWARDZERO; }
int fesetround(int round) {
    if (round & ~FE_TOWARDZERO) return -1;
    writeControl((readControl() & ~(uint64_t)FE_TOWARDZERO) | round);
    return 0;
}
int fegetenv(fenv_t *environment) {
    *environment = (fenv_t){readStatus(), readControl()};
    return 0;
}
int feholdexcept(fenv_t *environment) {
    fegetenv(environment);
    writeControl(environment->__fpcr & ~(uint64_t)(FE_ALL_EXCEPT << 8));
    return feclearexcept(FE_ALL_EXCEPT);
}
int fesetenv(const fenv_t *environment) {
    writeControl(environment->__fpcr);
    writeStatus(environment->__fpsr);
    return 0;
}
int feupdateenv(const fenv_t *environment) {
    int exceptions = fetestexcept(FE_ALL_EXCEPT);
    fesetenv(environment);
    return feraiseexcept(exceptions);
}

double sqrt(double value) {
    __asm__ ("fsqrt %d0, %d1" : "=w"(value) : "w"(value));
    return value;
}
long double ldexpl(long double value, int power) { return scalbnl(value, power); }
int __fpclassifyd(double value) { return fpclassify(value); }
struct __double2 __sincos_stret(double angle) { return (struct __double2){sin(angle), cos(angle)}; }
struct __float2 __sincosf_stret(float angle) { return (struct __float2){sinf(angle), cosf(angle)}; }
