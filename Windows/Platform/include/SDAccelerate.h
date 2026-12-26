// The functions of Apple's Accelerate that the app uses, with the same names, arguments and results.
#pragma once
#include <stdint.h>
#ifndef __clang__
#define _Nonnull
#define _Nullable
#endif
#ifdef __cplusplus
extern "C" {
#endif

typedef unsigned long long vDSP_Length;
typedef long long vDSP_Stride;
typedef int32_t FFTDirection;
typedef int32_t FFTRadix;
typedef struct { float real, imag; } DSPComplex;
typedef struct { float *_Nonnull realp; float *_Nonnull imagp; } DSPSplitComplex;
typedef struct OpaqueFFTSetup *FFTSetup;

#define SD_IN const float *_Nonnull
#define SD_OUT float *_Nonnull

void vDSP_vclr(SD_OUT c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vadd(SD_IN a, vDSP_Stride ia, SD_IN b, vDSP_Stride ib, SD_OUT c, vDSP_Stride ic, vDSP_Length n);
void vDSP_vmul(SD_IN a, vDSP_Stride ia, SD_IN b, vDSP_Stride ib, SD_OUT c, vDSP_Stride ic, vDSP_Length n);
/// c = a * b + d
void vDSP_vsma(SD_IN a, vDSP_Stride ia, SD_IN b, SD_IN c, vDSP_Stride ic, SD_OUT d, vDSP_Stride id, vDSP_Length n);
void vDSP_vsmul(SD_IN a, vDSP_Stride ia, SD_IN b, SD_OUT c, vDSP_Stride ic, vDSP_Length n);
/// d = a * b + c
void vDSP_vsmsa(SD_IN a, vDSP_Stride ia, SD_IN b, SD_IN c, SD_OUT d, vDSP_Stride id, vDSP_Length n);
/// d = (a + b) * c
void vDSP_vasm(SD_IN a, vDSP_Stride ia, SD_IN b, vDSP_Stride ib, SD_IN c, SD_OUT d, vDSP_Stride id, vDSP_Length n);
/// The level goes on from where it was left.
void vDSP_vrampmul(SD_IN i, vDSP_Stride is, SD_OUT start, SD_IN step, SD_OUT o, vDSP_Stride os, vDSP_Length n);
void vDSP_vrampmuladd(SD_IN i, vDSP_Stride is, SD_OUT start, SD_IN step, SD_OUT o, vDSP_Stride os, vDSP_Length n);
void vDSP_maxv(SD_IN a, vDSP_Stride ia, SD_OUT c, vDSP_Length n);
void vDSP_minv(SD_IN a, vDSP_Stride ia, SD_OUT c, vDSP_Length n);
void vDSP_maxmgv(SD_IN a, vDSP_Stride ia, SD_OUT c, vDSP_Length n);
void vDSP_svesq(SD_IN a, vDSP_Stride ia, SD_OUT c, vDSP_Length n);
void vDSP_svemg(SD_IN a, vDSP_Stride ia, SD_OUT c, vDSP_Length n);
void vDSP_rmsqv(SD_IN a, vDSP_Stride ia, SD_OUT c, vDSP_Length n);
void vDSP_distancesq(SD_IN a, vDSP_Stride ia, SD_IN b, vDSP_Stride ib, SD_OUT c, vDSP_Length n);
/// In decibels against `b`: 10 log for power (`flag` 0), 20 log for amplitude (1).
void vDSP_vdbcon(SD_IN a, vDSP_Stride ia, SD_IN b, SD_OUT c, vDSP_Stride ic, vDSP_Length n, unsigned int flag);
/// At most `b` changes of sign: where the last one is, and how many.
void vDSP_nzcros(SD_IN a, vDSP_Stride ia, vDSP_Length b, vDSP_Length *_Nonnull c, vDSP_Length *_Nonnull d, vDSP_Length n);
/// c (m by n) = a (m by p) times b (p by n), by rows.
void vDSP_mmul(SD_IN a, vDSP_Stride ia, SD_IN b, vDSP_Stride ib, SD_OUT c, vDSP_Stride ic, vDSP_Length m, vDSP_Length n, vDSP_Length p);
/// c (m by n) from a (n by m).
void vDSP_mtrans(SD_IN a, vDSP_Stride ia, SD_OUT c, vDSP_Stride ic, vDSP_Length m, vDSP_Length n);
void vDSP_hann_window(SD_OUT c, vDSP_Length n, int32_t flag);
void vDSP_ctoz(const DSPComplex *_Nonnull c, vDSP_Stride ic, const DSPSplitComplex *_Nonnull z, vDSP_Stride iz, vDSP_Length n);
void vDSP_zvmags(const DSPSplitComplex *_Nonnull a, vDSP_Stride ia, SD_OUT c, vDSP_Stride ic, vDSP_Length n);
FFTSetup _Nullable vDSP_create_fftsetup(vDSP_Length log2n, FFTRadix radix);
void vDSP_destroy_fftsetup(FFTSetup _Nullable setup);
/// Of 2^log2n real numbers, in place, as Apple's: twice the usual result, the last band's in the first's imaginary part. Forward only.
void vDSP_fft_zrip(FFTSetup _Nonnull setup, const DSPSplitComplex *_Nonnull c, vDSP_Stride ic, vDSP_Length log2n, FFTDirection direction);
void vvsqrtf(SD_OUT y, SD_IN x, const int32_t *_Nonnull n);

#undef SD_IN
#undef SD_OUT
#ifdef __cplusplus
}
#endif
