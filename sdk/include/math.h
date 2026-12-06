/* SPDX-License-Identifier: MIT
 * C99 declarations and Darwin classification constants. Declarations alone do
 * not imply runtime support; missing implementations remain link errors. */
#ifndef MINE_MATH_H
#define MINE_MATH_H
#define MATH_ERRNO 1
#define MATH_ERREXCEPT 2
#if defined(__FAST_MATH__)
#define math_errhandling 0
#else
#define math_errhandling MATH_ERREXCEPT
#endif
typedef float float_t;
typedef double double_t;
#define HUGE_VAL __builtin_huge_val()
#define HUGE_VALF __builtin_huge_valf()
#define HUGE_VALL __builtin_huge_vall()
#ifndef INFINITY
#define INFINITY HUGE_VALF
#endif
#ifndef NAN
#define NAN __builtin_nanf("")
#endif
#define FP_NAN 1
#define FP_INFINITE 2
#define FP_ZERO 3
#define FP_NORMAL 4
#define FP_SUBNORMAL 5
#define FP_ILOGB0 (-2147483647 - 1)
#define FP_ILOGBNAN (-2147483647 - 1)
#define fpclassify(x)                                                                              \
    __builtin_fpclassify(FP_NAN, FP_INFINITE, FP_NORMAL, FP_SUBNORMAL, FP_ZERO, (x))
#define isfinite(x) __builtin_isfinite(x)
#define isinf(x) __builtin_isinf(x)
#define isnan(x) __builtin_isnan(x)
#define isnormal(x) __builtin_isnormal(x)
#define signbit(x) __builtin_signbit(x)
#define isgreater(x, y) __builtin_isgreater((x), (y))
#define isgreaterequal(x, y) __builtin_isgreaterequal((x), (y))
#define isless(x, y) __builtin_isless((x), (y))
#define islessequal(x, y) __builtin_islessequal((x), (y))
#define islessgreater(x, y) __builtin_islessgreater((x), (y))
#define isunordered(x, y) __builtin_isunordered((x), (y))
#ifdef __cplusplus
extern "C" {
#endif
int __fpclassifyf(float);
int __fpclassifyd(double);
int __fpclassifyl(long double);
int __isfinitef(float);
int __isfinited(double);
int __isfinitel(long double);
double __exp10(double);
float __exp10f(float);
struct __double2 { double __sinval,__cosval; };
struct __float2 { float __sinval,__cosval; };
struct __double2 __sincos_stret(double);
struct __float2 __sincosf_stret(float);
double __cospi(double);
#define MINE_MATH_UNARY(name)                                                                      \
    double name(double);                                                                           \
    float name##f(float);                                                                          \
    long double name##l(long double);
#define MINE_MATH_BINARY(name)                                                                     \
    double name(double, double);                                                                   \
    float name##f(float, float);                                                                   \
    long double name##l(long double, long double);
MINE_MATH_UNARY(acos)
MINE_MATH_UNARY(asin)
MINE_MATH_UNARY(atan)
MINE_MATH_UNARY(cos)
MINE_MATH_UNARY(sin)
MINE_MATH_UNARY(tan)
MINE_MATH_UNARY(acosh)
MINE_MATH_UNARY(asinh)
MINE_MATH_UNARY(atanh)
MINE_MATH_UNARY(cosh)
MINE_MATH_UNARY(sinh)
MINE_MATH_UNARY(tanh)
MINE_MATH_UNARY(exp)
MINE_MATH_UNARY(exp2)
MINE_MATH_UNARY(expm1)
MINE_MATH_UNARY(log)
MINE_MATH_UNARY(log10)
MINE_MATH_UNARY(log1p)
MINE_MATH_UNARY(log2)
MINE_MATH_UNARY(logb)
MINE_MATH_UNARY(cbrt)
MINE_MATH_UNARY(fabs)
MINE_MATH_UNARY(sqrt)
MINE_MATH_UNARY(erf)
MINE_MATH_UNARY(erfc)
MINE_MATH_UNARY(lgamma)
MINE_MATH_UNARY(tgamma)
MINE_MATH_UNARY(ceil)
MINE_MATH_UNARY(floor)
MINE_MATH_UNARY(nearbyint)
MINE_MATH_UNARY(rint)
MINE_MATH_UNARY(round)
MINE_MATH_UNARY(trunc)
MINE_MATH_BINARY(atan2)
MINE_MATH_BINARY(pow)
MINE_MATH_BINARY(hypot)
MINE_MATH_BINARY(fmod)
MINE_MATH_BINARY(remainder)
MINE_MATH_BINARY(copysign)
MINE_MATH_BINARY(nextafter)
MINE_MATH_BINARY(fdim)
MINE_MATH_BINARY(fmax)
MINE_MATH_BINARY(fmin)
double j0(double);
double j1(double);
double jn(int,double);
double y0(double);
double y1(double);
double yn(int,double);
double lgamma_r(double, int *);
float lgammaf_r(float, int *);
long double lgammal_r(long double, int *);
#undef MINE_MATH_UNARY
#undef MINE_MATH_BINARY
#define MINE_MATH_OTHER(type, suffix)                                                              \
    type frexp##suffix(type, int *);                                                               \
    type ldexp##suffix(type, int);                                                                 \
    type modf##suffix(type, type *);                                                               \
    type scalbn##suffix(type, int);                                                                \
    type scalbln##suffix(type, long);                                                              \
    int ilogb##suffix(type);                                                                       \
    long lrint##suffix(type);                                                                      \
    long long llrint##suffix(type);                                                                \
    long lround##suffix(type);                                                                     \
    long long llround##suffix(type);                                                               \
    type remquo##suffix(type, type, int *);                                                        \
    type nan##suffix(const char *);                                                                \
    type nexttoward##suffix(type, long double);                                                    \
    type fma##suffix(type, type, type);
MINE_MATH_OTHER(double, )
MINE_MATH_OTHER(float, f)
MINE_MATH_OTHER(long double, l)
#undef MINE_MATH_OTHER
#ifdef __cplusplus
}
#endif
#endif
