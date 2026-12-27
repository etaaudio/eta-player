/* For a song an output can't take as it is, when the user wants it to play anyway: another sample rate, and fewer bits with dither. Both players use it
 * (output.c, mac/App/Output.c). Plain C: tests/test_convert.c. SPDX-License-Identifier: MIT */
#ifndef CONVERT_H
#define CONVERT_H
#include <math.h>
#include <stdlib.h>
#include "device.h"

enum { CONV_PIECE = 512 };   /* frames made at a time */

/* What to ask the output for, the best first: the i-th try. The song's own rate, then a multiple of it, then the next higher one, then the highest below, where
 * a whole part of the song's counts a little more. Each with 24 bits first, then 16. false: no more. */
static inline bool conv_try(uint32_t song, int i, eta_phys *q, uint32_t *rate)
{
    static const uint32_t R[] = { 32000, 44100, 48000, 88200, 96000, 176400, 192000, 352800, 384000, 705600, 768000 };
    double c[12];
    uint32_t r[12];
    int n = 0;
    r[n] = song; c[n++] = 0;
    for (size_t k = 0; k < sizeof R / sizeof *R; k++) {
        if (R[k] == song) continue;
        double cost = R[k] > song ? (R[k] % song ? 2e6 : 1e6) + R[k] : 4e6 - R[k] * (song % R[k] ? 1 : 1.1);
        int at = n++;
        for (; at > 0 && c[at - 1] > cost; at--) { c[at] = c[at - 1]; r[at] = r[at - 1]; }
        c[at] = cost; r[at] = R[k];
    }
    if (i >= 2 * n) return false;
    *rate = r[i / 2];
    *q = i % 2 ? ETA_PHYS_S16 : ETA_PHYS_S24_3;
    return true;
}

/* A low-pass (windowed sinc, 120 dB) at out/in = l/m: flat to 20 kHz between 44.1 and 48 kHz, and nothing left that would come back as another tone. */
typedef struct {
    eta_phys p, q;
    uint32_t in, out, l, m, taps, phase, have;
    double *h, *x;   /* h: `taps` for each of the l places between two frames; x: the song's last frames, in pairs */
    uint8_t *raw;    /* room for the song's next ones */
    uint64_t dice;
    uint32_t still;  /* frames of silence in a row */
} conv;

static inline double conv_i0(double x) { double s = 1, t = 1; for (int k = 1; t > s * 1e-17; k++) { t *= x / (2 * k) * (x / (2 * k)); s += t; } return s; }
static inline void conv_close(conv *c) { free(c->h); free(c->x); free(c->raw); memset(c, 0, sizeof *c); }
/* false: not enough memory, or a pair of rates no output has. */
static inline bool conv_open(conv *c, eta_phys p, uint32_t in, eta_phys q, uint32_t out)
{
    const double PI = 3.14159265358979323846, BETA = 0.1102 * (120 - 8.7);
    uint32_t a = in, b = out;
    if (!in || !out || p == ETA_PHYS_DSD32 || p == ETA_PHYS_F32 || (q != ETA_PHYS_S16 && q != ETA_PHYS_S24_3)) return false;
    while (b) { uint32_t t = a % b; a = b; b = t; }
    *c = (conv){ .p = p, .q = q, .in = in, .out = out, .l = out / a, .m = in / a, .taps = 1, .dice = 0x9E3779B97F4A7C15u };
    double half = (in < out ? in : out) / 2.0 / in, wide = 0.093 * half;   /* in parts of the song's rate: where nothing may be left, and how wide the way down is */
    if (in != out) c->taps = 2 * (uint32_t)ceil((120 - 8) / (2.285 * 2 * PI * wide) / 2);
    if ((uint64_t)c->l * c->taps > 4000000) return false;
    size_t room = (size_t)c->taps + (size_t)((uint64_t)CONV_PIECE * c->m / c->l) + 4;
    c->h = malloc((size_t)c->l * c->taps * sizeof *c->h);
    c->x = calloc(2 * room, sizeof *c->x);
    c->raw = malloc(room * 8);
    if (!c->h || !c->x || !c->raw) { conv_close(c); return false; }
    c->have = c->taps / 2;   /* silence before the first frame, so that the song starts at once */
    c->h[0] = 1;
    for (uint32_t j = 0; c->taps > 1 && j < c->l; j++) {
        double *h = c->h + (size_t)j * c->taps, sum = 0;
        for (uint32_t k = 0; k < c->taps; k++) {
            double t = (double)k - c->taps / 2.0 - (double)j / c->l, u = 2 * t / c->taps, s = 2 * (half - wide / 2) * t;
            h[k] = u * u >= 1 ? 0 : (fabs(s) < 1e-12 ? 1 : sin(PI * s) / (PI * s)) * conv_i0(BETA * sqrt(1 - u * u));
            sum += h[k];
        }
        for (uint32_t k = 0; k < c->taps; k++) h[k] /= sum;
    }
    return true;
}
/* How many frames of the song the next n (at most CONV_PIECE) need. */
static inline uint32_t conv_need(const conv *c, uint32_t n)
{
    if (!n) return 0;
    uint32_t end = (uint32_t)((c->phase + (uint64_t)(n - 1) * c->m) / c->l) + c->taps;
    return end > c->have ? end - c->have : 0;
}
static inline double conv_dice(conv *c) { c->dice ^= c->dice << 13; c->dice ^= c->dice >> 7; c->dice ^= c->dice << 17; return (double)(c->dice >> 32) / 4294967296.0; }
/* conv_need(n) frames in, n out. */
static inline void conv_run(conv *c, const uint8_t *in, uint32_t fresh, uint8_t *out, uint32_t n)
{
    uint32_t b = frame_bytes(c->p) / 2, w = frame_bytes(c->q) / 2, at = 0;
    int left = c->p == ETA_PHYS_S24_4 ? 8 : 32 - 8 * (int)b;
    double top = w == 2 ? 32768 : 8388608;
    for (uint32_t i = 0; i < 2 * fresh; i++, in += b) {
        uint32_t u = 0;
        for (uint32_t k = 0; k < b; k++) u |= (uint32_t)in[k] << 8 * k;
        c->x[2 * (size_t)c->have + i] = (int32_t)(u << left) / 2147483648.0;
    }
    c->have += fresh;
    for (uint32_t i = 0; i < n; i++) {
        const double *h = c->h + (size_t)c->phase * c->taps, *x = c->x + 2 * (size_t)at;
        double s[2] = { 0, 0 };
        for (uint32_t k = 0; k < c->taps; k++) { s[0] += h[k] * x[2 * k]; s[1] += h[k] * x[2 * k + 1]; }
        c->still = s[0] == 0 && s[1] == 0 ? c->still + (c->still < 1u << 30) : 0;
        for (int e = 0; e < 2; e++) {
            double v = s[e] * top;
            if (c->still < 1000) v += conv_dice(c) - conv_dice(c);   /* the dither, two dice: what rounding does is then noise that doesn't follow the music. None in long silence */
            v = floor(v + 0.5);
            int32_t y = (int32_t)(v > top - 1 ? top - 1 : v < -top ? -top : v);
            for (uint32_t k = 0; k < w; k++) *out++ = (uint8_t)((uint32_t)y >> 8 * k);
        }
        uint64_t next = (uint64_t)c->phase + c->m;
        at += (uint32_t)(next / c->l);
        c->phase = (uint32_t)(next % c->l);
    }
    c->have -= at;
    memmove(c->x, c->x + 2 * (size_t)at, 2 * (size_t)c->have * sizeof *c->x);
}
#endif
