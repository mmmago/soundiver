// Accelerate's functions, see SDAccelerate.h. Loops that the compiler makes vectors of.
#pragma float_control(precise, off)
#include "include/SDAccelerate.h"
#include <algorithm>
#include <cmath>
#include <complex>
#include <cstring>
#include <vector>

typedef vDSP_Length L;
typedef vDSP_Stride S;
#define EACH for (L k = 0; k < n; k++)

void vDSP_vclr(float *c, S ic, L n) { if (ic == 1) memset(c, 0, (size_t)n * 4); else EACH c[k * ic] = 0; }
void vDSP_vadd(const float *a, S ia, const float *b, S ib, float *c, S ic, L n) {
    if (ia == 1 && ib == 1 && ic == 1) EACH c[k] = a[k] + b[k]; else EACH c[k * ic] = a[k * ia] + b[k * ib];
}
void vDSP_vmul(const float *a, S ia, const float *b, S ib, float *c, S ic, L n) {
    if (ia == 1 && ib == 1 && ic == 1) EACH c[k] = a[k] * b[k]; else EACH c[k * ic] = a[k * ia] * b[k * ib];
}
void vDSP_vsma(const float *a, S ia, const float *b, const float *c, S ic, float *d, S id, L n) {
    float s = *b;
    if (ia == 1 && ic == 1 && id == 1) EACH d[k] = a[k] * s + c[k]; else EACH d[k * id] = a[k * ia] * s + c[k * ic];
}
void vDSP_vsmul(const float *a, S ia, const float *b, float *c, S ic, L n) {
    float s = *b;
    if (ia == 1 && ic == 1) EACH c[k] = a[k] * s; else EACH c[k * ic] = a[k * ia] * s;
}
void vDSP_vsmsa(const float *a, S ia, const float *b, const float *c, float *d, S id, L n) {
    float s = *b, t = *c;
    EACH d[k * id] = a[k * ia] * s + t;
}
void vDSP_vasm(const float *a, S ia, const float *b, S ib, const float *c, float *d, S id, L n) {
    float s = *c;
    if (ia == 1 && ib == 1 && id == 1) EACH d[k] = (a[k] + b[k]) * s; else EACH d[k * id] = (a[k * ia] + b[k * ib]) * s;
}
void vDSP_vrampmul(const float *i, S is, float *start, const float *step, float *o, S os, L n) {
    float from = *start, by = *step;
    EACH o[k * os] = i[k * is] * (from + by * (float)(int32_t)k);
    *start = from + by * (float)n;
}
void vDSP_vrampmuladd(const float *i, S is, float *start, const float *step, float *o, S os, L n) {
    float from = *start, by = *step;
    EACH o[k * os] += i[k * is] * (from + by * (float)(int32_t)k);
    *start = from + by * (float)n;
}
void vDSP_maxv(const float *a, S ia, float *c, L n) { float m = -INFINITY; EACH m = std::max(m, a[k * ia]); *c = m; }
void vDSP_minv(const float *a, S ia, float *c, L n) { float m = INFINITY; EACH m = std::min(m, a[k * ia]); *c = m; }
void vDSP_maxmgv(const float *a, S ia, float *c, L n) { float m = 0; EACH m = std::max(m, fabsf(a[k * ia])); *c = m; }
void vDSP_svesq(const float *a, S ia, float *c, L n) { float s = 0; EACH s += a[k * ia] * a[k * ia]; *c = s; }
void vDSP_rmsqv(const float *a, S ia, float *c, L n) { float s = 0; vDSP_svesq(a, ia, &s, n); *c = n ? sqrtf(s / (float)n) : NAN; }
void vDSP_distancesq(const float *a, S ia, const float *b, S ib, float *c, L n) { float s = 0; EACH { float d = a[k * ia] - b[k * ib]; s += d * d; } *c = s; }
void vDSP_vdbcon(const float *a, S ia, const float *b, float *c, S ic, L n, unsigned int flag) {
    float scale = flag ? 20.0f : 10.0f, zero = *b;
    EACH c[k * ic] = scale * log10f(a[k * ia] / zero);
}
void vDSP_nzcros(const float *a, S ia, L b, L *c, L *d, L n) {
    L found = 0, last = 0;
    for (L k = 1; k < n && found < b; k++) if (std::signbit(a[k * ia]) != std::signbit(a[(k - 1) * ia])) { found++; last = k; }
    *c = found == b ? last * ia : 0;
    *d = found;
}
void vDSP_mmul(const float *a, S ia, const float *b, S ib, float *c, S ic, L m, L n, L p) {
    std::vector<float> row((size_t)n);
    for (L i = 0; i < m; i++) {
        std::fill(row.begin(), row.end(), 0.0f);
        for (L q = 0; q < p; q++) {
            float s = a[(i * p + q) * ia];
            const float *from = b + q * n * ib;
            float *to = row.data();
            if (ib == 1) for (L j = 0; j < n; j++) to[j] += s * from[j]; else for (L j = 0; j < n; j++) to[j] += s * from[j * ib];
        }
        for (L j = 0; j < n; j++) c[(i * n + j) * ic] = row[(size_t)j];
    }
}
void vDSP_mtrans(const float *a, S ia, float *c, S ic, L m, L n) {
    std::vector<float> made((size_t)(m * n));
    for (L i = 0; i < m; i++) for (L j = 0; j < n; j++) made[(size_t)(i * n + j)] = a[(j * m + i) * ia];
    for (L k = 0; k < m * n; k++) c[k * ic] = made[(size_t)k];
}
void vDSP_hann_window(float *c, L n, int32_t flag) {
    double scale = flag & 2 ? 0.8165 : 0.5;
    L count = flag & 1 ? (n + 1) / 2 : n;
    for (L k = 0; k < count; k++) c[k] = (float)(scale * (1 - cos(2 * 3.14159265358979323846 * (double)k / (double)n)));
}
void vDSP_ctoz(const DSPComplex *c, S ic, const DSPSplitComplex *z, S iz, L n) {
    // `ic` counts floats: 2 for numbers that follow each other.
    auto from = (const float *)c;
    EACH { z->realp[k * iz] = from[k * ic]; z->imagp[k * iz] = from[k * ic + 1]; }
}
void vDSP_zvmags(const DSPSplitComplex *a, S ia, float *c, S ic, L n) { EACH { float r = a->realp[k * ia], i = a->imagp[k * ia]; c[k * ic] = r * r + i * i; } }
void vvsqrtf(float *y, const float *x, const int32_t *n) { for (int32_t k = 0; k < *n; k++) y[k] = sqrtf(x[k]); }

// ---- FFT

struct OpaqueFFTSetup { L most; std::vector<float> cosines, sines; };

FFTSetup vDSP_create_fftsetup(L log2n, FFTRadix) {
    if (log2n < 1 || log2n > 24) return nullptr;
    auto s = new OpaqueFFTSetup{log2n, {}, {}};
    size_t half = (size_t)1 << (log2n - 1), size = half * 2;
    s->cosines.resize(half);
    s->sines.resize(half);
    for (size_t k = 0; k < half; k++) {
        double angle = -2 * 3.14159265358979323846 * (double)k / (double)size;
        s->cosines[k] = (float)cos(angle);
        s->sines[k] = (float)sin(angle);
    }
    return s;
}
void vDSP_destroy_fftsetup(FFTSetup s) { delete s; }

void vDSP_fft_zrip(FFTSetup s, const DSPSplitComplex *c, S ic, L log2n, FFTDirection direction) {
    if (log2n < 2 || log2n > s->most || direction != 1 || ic != 1) return;
    float *re = c->realp, *im = c->imagp;
    size_t n = (size_t)1 << (log2n - 1), table = (size_t)1 << s->most;
    // The numbers two by two as complex ones, half as many: their transform, then the real one's out of it.
    for (size_t i = 1, j = 0; i < n; i++) {
        size_t bit = n >> 1;
        for (; j & bit; bit >>= 1) j ^= bit;
        j ^= bit;
        if (i < j) { std::swap(re[i], re[j]); std::swap(im[i], im[j]); }
    }
    std::vector<float> wr(n / 2 + 1), wi(n / 2 + 1);
    for (size_t size = 2; size <= n; size *= 2) {
        size_t half = size / 2, step = table / size;
        for (size_t k = 0; k < half; k++) { wr[k] = s->cosines[k * step]; wi[k] = s->sines[k * step]; }
        for (size_t at = 0; at < n; at += size) {
            float *ar = re + at, *ai = im + at, *br = ar + half, *bi = ai + half;
            for (size_t k = 0; k < half; k++) {
                float tr = br[k] * wr[k] - bi[k] * wi[k], ti = br[k] * wi[k] + bi[k] * wr[k];
                br[k] = ar[k] - tr;
                bi[k] = ai[k] - ti;
                ar[k] += tr;
                ai[k] += ti;
            }
        }
    }
    float first = re[0], other = im[0];
    re[0] = 2 * (first + other);
    im[0] = 2 * (first - other);
    size_t step = table / (2 * n);
    for (size_t k = 1; k <= n / 2; k++) {
        size_t m = n - k;
        float er = re[k] + re[m], ei = im[k] - im[m], or_ = im[k] + im[m], oi = re[m] - re[k];
        float c1 = s->cosines[k * step], s1 = s->sines[k * step];
        float tr = or_ * c1 - oi * s1, ti = or_ * s1 + oi * c1;
        re[k] = er + tr;
        im[k] = ei + ti;
        re[m] = er - tr;
        im[m] = ti - ei;
    }
}

#pragma float_control(precise, on)
void vDSP_svemg(const float *a, S ia, float *c, L n) { float s = 0; EACH s += fabsf(a[k * ia]); *c = s; }
