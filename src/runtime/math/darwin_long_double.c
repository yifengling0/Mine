/* SPDX-License-Identifier: MIT -- C99 long double and remaining binary32/64 math wrappers over OpenLibm. */
#include <math.h>
#include <stdint.h>
#include <fenv.h>

long double acoshl(long double x) { return (long double)acosh((double)x); }
long double acosl(long double x) { return (long double)acos((double)x); }
float asinhf(float x) { return (float)asinh((double)x); }
long double asinhl(long double x) { return (long double)asinh((double)x); }
long double asinl(long double x) { return (long double)asin((double)x); }
long double atan2l(long double y, long double x) { return (long double)atan2((double)y, (double)x); }
float atanhf(float x) { return (float)atanh((double)x); }
long double atanhl(long double x) { return (long double)atanh((double)x); }
long double cbrtl(long double x) { return (long double)cbrt((double)x); }
long double ceill(long double x) { return (long double)ceil((double)x); }
long double coshl(long double x) { return (long double)cosh((double)x); }
long double erfcl(long double x) { return (long double)erfc((double)x); }
long double erfl(long double x) { return (long double)erf((double)x); }
long double expl(long double x) { return (long double)exp((double)x); }
long double expm1l(long double x) { return (long double)expm1((double)x); }

double fdim(double x, double y) {
    if (isnan(x)) return x;
    if (isnan(y)) return y;
    return x > y ? x - y : 0.0;
}
float fdimf(float x, float y) {
    if (isnan(x)) return x;
    if (isnan(y)) return y;
    return x > y ? x - y : 0.0f;
}
long double fdiml(long double x, long double y) {
    if (isnan((double)x)) return x;
    if (isnan((double)y)) return y;
    return x > y ? x - y : 0.0L;
}

long double fmal(long double x, long double y, long double z) {
    return (long double)fma((double)x, (double)y, (double)z);
}
long double fmaxl(long double x, long double y) { return (long double)fmax((double)x, (double)y); }
long double fminl(long double x, long double y) { return (long double)fmin((double)x, (double)y); }
long double hypotl(long double x, long double y) { return (long double)hypot((double)x, (double)y); }

/* Accurate double-precision Lanczos approximation for lgamma_r. */
double lgamma_r(double x, int *signgamp) {
    static const double g = 7.0;
    static const double p[9] = {
        0.99999999999980993227684700473478,
        676.520368121885098567009190444019,
        -1259.13921672240287047156078755283,
        771.3234287776530788486528258894,
        -176.61502916214059906584551354,
        12.507343278686904814458936853,
        -0.13857109526572011689554707,
        9.984369578019570859563e-6,
        1.50563273514931155834e-7
    };
    const double pi = 3.14159265358979323846264338327950288;
    const double log_sqrt_2pi = 0.91893853320467274178032973640562;
    if (signgamp) *signgamp = 1;
    if (isnan(x)) return x;
    if (isinf(x)) return fabs(x);
    if (x <= 0.0 && floor(x) == x) return 1.0 / 0.0;
    if (x < 0.5) {
        double s = sin(pi * x);
        if (signgamp) *signgamp = (s < 0.0) ? -1 : 1;
        return log(pi) - log(fabs(s)) - lgamma_r(1.0 - x, 0);
    }
    x -= 1.0;
    double a = p[0];
    for (int i = 1; i < 9; ++i) a += p[i] / (x + (double)i);
    double t = x + g + 0.5;
    return log_sqrt_2pi + (x + 0.5) * log(t) - t + log(a);
}
float lgammaf_r(float x, int *signgamp) { return (float)lgamma_r((double)x, signgamp); }
long double lgammal_r(long double x, int *signgamp) { return (long double)lgamma_r((double)x, signgamp); }

long double log10l(long double x) { return (long double)log10((double)x); }
long double log1pl(long double x) { return (long double)log1p((double)x); }
long double log2l(long double x) { return (long double)log2((double)x); }
long double logbl(long double x) { return (long double)logb((double)x); }
long double logl(long double x) { return (long double)log((double)x); }

double nan(const char *tagp) { (void)tagp; return __builtin_nan(""); }
long double nanl(const char *tagp) { (void)tagp; return __builtin_nanl(""); }

double nearbyint(double x) {
    fenv_t env;
    fegetenv(&env);
    double r = rint(x);
    fesetenv(&env);
    return r;
}
float nearbyintf(float x) {
    fenv_t env;
    fegetenv(&env);
    float r = rintf(x);
    fesetenv(&env);
    return r;
}
long double nearbyintl(long double x) { return (long double)nearbyint((double)x); }

long double nextafterl(long double x, long double y) {
    return (long double)nextafter((double)x, (double)y);
}
long double remainderl(long double x, long double y) {
    return (long double)remainder((double)x, (double)y);
}

double remquo(double x, double y, int *quo) {
    if (quo) *quo = 0;
    if (isnan(x) || isnan(y) || isinf(x) || y == 0.0) return x - x + (y - y) + (0.0 / 0.0);
    double r = remainder(x, y);
    if (quo) {
        double q = round((x - r) / y);
        long long qi = (long long)fmod(q, 128.0);
        *quo = (int)qi;
    }
    return r;
}
float remquof(float x, float y, int *quo) {
    return (float)remquo((double)x, (double)y, quo);
}
long double remquol(long double x, long double y, int *quo) {
    return (long double)remquo((double)x, (double)y, quo);
}

long double rintl(long double x) { return (long double)rint((double)x); }
long double roundl(long double x) { return (long double)round((double)x); }
long double sinhl(long double x) { return (long double)sinh((double)x); }
long double tanhl(long double x) { return (long double)tanh((double)x); }
long double tanl(long double x) { return (long double)tan((double)x); }
long double tgammal(long double x) { return (long double)tgamma((double)x); }
long double truncl(long double x) { return (long double)trunc((double)x); }
