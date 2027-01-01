#ifndef RESONA_H
#define RESONA_H
#include <stdint.h>
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
// Mono Float32 at 16 kHz. Buffers are disjoint, caller-owned and valid for
// the duration of the synchronous call. 0 success, -1 invalid, -2 cancelled.
typedef int32_t (*ResonaCancelled)(void *);
int32_t resona_wsola(const float *input, size_t count, float *output, size_t target,
                     ResonaCancelled cancelled, void *context);
// 16 kHz mono, 2..480000 samples. Row-major filters [80,201], output [80,3000].
int32_t resona_mel(const float *input, size_t n, const float *filters, size_t nf, float *out, size_t m);
// TinyVoca 24000 Hz. 2..384 frames. Input widths 1,98,36,256. Output width 256.
int32_t resona_synthesize(const float *f0,size_t frames,const float *harmonic,size_t nh,const float *noise,size_t nn,const float *excitation,size_t ne,float *output,size_t m);
// Planar stereo [2,65536] at 44100 Hz, normalized complex planes [4,2048,64].
int32_t resona_demucs_analysis(const float *wave, size_t n, float *features, size_t m);
int32_t resona_demucs_inverse(const float *spectrum, size_t n, const float *time, size_t m, float *out, size_t len);
// ECAPA [48000] 16 kHz mono to [301,80]. Tone 22050 Hz [32768] to [513,128] or [65536] to [256,513].
int32_t resona_speaker(const float *pcm,size_t n,float *features,size_t m);
int32_t resona_tone_spectrum(const float *pcm,size_t n,float *features,size_t m);
int32_t resona_resample(const float *pcm,size_t n,uint32_t src,float *output,size_t m,uint32_t dst);
int32_t resona_overlap(const float *left, const float *right, float *output, size_t n);
#ifdef __cplusplus
}
#endif
#endif
