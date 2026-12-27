/* For a song an output can't take as it is, when the user wants it to play anyway: another sample rate, and fewer bits with dither; the volume; and, as BAE has them,
 * crossfeed and DSD. Both players use it
 * (output.c, mac/App/Output.c). Plain C: tests/test_convert.c. SPDX-License-Identifier: MIT */
#ifndef CONVERT_H
#define CONVERT_H
#include <math.h>
#include <stdlib.h>
#include "device.h"
#include "dsd.h"

enum { CONV_PIECE = 512 };   /* frames made at a time */

enum { CONV_RATES = 11 };
static const uint32_t CONV_RATE[CONV_RATES] = { 32000, 44100, 48000, 88200, 96000, 176400, 192000, 352800, 384000, 705600, 768000 };
static inline int conv_base(uint32_t r) { return r % 11025 == 0 ? 44 : r % 48000 == 0 ? 48 : 0; }
/* What to ask the output for, the best first: the i-th try. The song's own rate, then a multiple of it, then the next higher one. For a song above all the output
 * has: the highest of its own kind (44.1 or 48 kHz and what is made of them), and only then of the other. Each with 24 bits first, then 16. false: no more.
 * ponytail: an output that says 18 or 20 bits gets 16; give conv a depth of its own if someone has one. */
static inline bool conv_try(uint32_t song, int i, eta_phys *q, uint32_t *rate)
{
    const uint32_t *R = CONV_RATE;
    double c[12];
    uint32_t r[12];
    int n = 0;
    r[n] = song; c[n++] = 0;
    for (size_t k = 0; k < CONV_RATES; k++) {
        if (R[k] == song) continue;
        double cost = R[k] > song ? (R[k] % song ? 2e6 : 1e6) + R[k] : (conv_base(song) == conv_base(R[k]) ? 4e6 : 6e6) - R[k];
        int at = n++;
        for (; at > 0 && c[at - 1] > cost; at--) { c[at] = c[at - 1]; r[at] = r[at - 1]; }
        c[at] = cost; r[at] = R[k];
    }
    if (i >= 2 * n) return false;
    *rate = r[i / 2];
    *q = i % 2 ? ETA_PHYS_S16 : ETA_PHYS_S24_3;
    return true;
}

/* The user's sample rate can be DSD too: 64, 128 or 256, as DoP in 24 bits at a 16th of its bits. */
static inline bool conv_is_dsd(uint32_t only) { return only == 64 || only == 128 || only == 256; }
static inline uint32_t conv_dsd_name(uint32_t rate) { return rate * 16 / (rate % 11025 ? 48000 : 44100); }
/* conv_try with it: that DSD in the song's kind (44.1 or 48 kHz), in the other, then the next lower ones, and only then PCM. */
static inline bool conv_try_as(uint32_t only, uint32_t song, int i, eta_phys *q, uint32_t *rate, bool *dsd)
{
    *dsd = false;
    for (uint32_t n = conv_is_dsd(only) ? only : 0; n >= 64; n /= 2, i -= 2) if (i < 2) {
        *rate = n * ((conv_base(song) == 48) == (i == 0) ? 48000 : 44100) / 16;
        *q = ETA_PHYS_S24_3;
        return *dsd = true;
    }
    return conv_try(song, i, q, rate);
}

/* Crossfeed, BAE's: some of each side reaches the other ear, later and without its highs, as from loudspeakers. db: how far below the direct sound; hz: where the highs
 * end, us: how late; hz 0: neither, as a resistor between the two sides does it. Both parts together are never louder than the song. */
typedef struct { double db, hz, us; } conv_feed;
enum { CONV_RING = 1024, CONV_STEP = 12 };   /* 700 us at 768 kHz; and the taps on the way up to DSD */

/* A low-pass (windowed sinc, 120 dB) at out/in = l/m: flat to 20 kHz between 44.1 and 48 kHz, and nothing left that would come back as another tone. */
typedef struct {
    eta_phys p, q;
    uint32_t in, out, l, m, taps, phase, have;
    double *h, *x;   /* h: `taps` for each of the l places between two frames; x: the song's last frames, in pairs */
    uint8_t *raw;    /* room for the song's next ones */
    uint64_t dice;
    uint32_t still;  /* frames of silence in a row */
    double gain;     /* the volume now; below 0: none yet */
    bool whole;      /* the same rate, and room for all of the song's bits: at full volume every sample stays as it is */
    bool fed;        /* crossfeed is on, */
    conv_feed feed;  /* like this */
    double fade, way[4], low[2], ring[2][CONV_RING];   /* 0 to 1: how much of it is heard. direct, across, the low-pass, the delay in frames: they glide */
    uint32_t place;
    bool dsd;
    uint8_t mark;    /* DoP's last */
    bae_sdm sdm[2];
    double up[16][CONV_STEP], past[2][CONV_STEP];
} conv;

/* The volume, 0 to 100, as the ear has it: 60 dB from the end to the beginning, and there nothing. */
static inline double conv_gain(int percent) { return percent >= 100 ? 1 : percent <= 0 ? 0 : pow(10, (percent - 100) * 0.03); }
/* How many of these n frames (24 bits) come before DSD as DoP that goes on to their end. It must never be converted or turned down: that makes noise of it. */
static inline uint32_t conv_before_dop(const uint8_t *b, uint32_t n)
{
    for (uint8_t next = 0; n; n--) {
        uint8_t l = b[6 * (size_t)n - 4], r = b[6 * (size_t)n - 1];
        if (l != r || (l != 0x05 && l != 0xFA) || (next && l != (uint8_t)~next)) break;
        next = l;
    }
    return n;
}

static inline double conv_i0(double x) { double s = 1, t = 1; for (int k = 1; t > s * 1e-17; k++) { t *= x / (2 * k) * (x / (2 * k)); s += t; } return s; }
static inline void conv_close(conv *c) { free(c->h); free(c->x); free(c->raw); memset(c, 0, sizeof *c); }
/* false: not enough memory, or a pair of rates no output has. */
static inline bool conv_open(conv *c, eta_phys p, uint32_t in, eta_phys q, uint32_t out)
{
    const double PI = 3.14159265358979323846, BETA = 0.1102 * (120 - 8.7);
    uint32_t a = in, b = out;
    if (!in || !out || p == ETA_PHYS_DSD32 || p == ETA_PHYS_F32 || (q != ETA_PHYS_S16 && q != ETA_PHYS_S24_3)) return false;
    while (b) { uint32_t t = a % b; a = b; b = t; }
    *c = (conv){ .p = p, .q = q, .in = in, .out = out, .l = out / a, .m = in / a, .taps = 1, .dice = 0x9E3779B97F4A7C15u, .gain = -1, .whole = in == out && song_bits(p) <= song_bits(q) };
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
/* What comes out is DSD, as DoP: after conv_open, with 24 bits. kind: BAE_SDM_STANDARD or BAE_SDM_PRECISION. */
static inline void conv_to_dsd(conv *c, int kind)
{
    c->dsd = true; c->whole = false; c->mark = 0xFA;
    for (int e = 0; e < 2; e++) bae_sdm_init(&c->sdm[e], kind, 16.0 * c->out);
    for (int j = 0; j < 16; j++) {   /* 16 bits a frame: a short low-pass is enough, the music ends far below */
        double sum = 0;
        for (int k = 0; k < CONV_STEP; k++) {
            double t = k - CONV_STEP / 2.0 + (j + 1) / 16.0, u = 2 * t / CONV_STEP;
            sum += c->up[j][k] = u * u >= 1 ? 0 : (fabs(t) < 1e-12 ? 1 : sin(BAE_PI * t) / (BAE_PI * t)) * conv_i0(12 * sqrt(1 - u * u));
        }
        for (int k = 0; k < CONV_STEP; k++) c->up[j][k] /= sum;
    }
}
static inline uint8_t *conv_dop(conv *c, const double s[2], uint8_t *out)
{
    c->mark = (uint8_t)~c->mark;
    for (int e = 0; e < 2; e++) {
        double *x = c->past[e];
        uint32_t bits = 0;
        memmove(x + 1, x, (CONV_STEP - 1) * sizeof *x);
        x[0] = s[e];
        for (int j = 0; j < 16; j++) {
            double v = 0;
            for (int k = 0; k < CONV_STEP; k++) v += c->up[j][k] * x[k];
            bits = bits << 1 | (uint32_t)bae_sdm_bit(&c->sdm[e], 0.5 * (v > 1 ? 1 : v < -1 ? -1 : v));
        }
        *out++ = (uint8_t)bits; *out++ = (uint8_t)(bits >> 8); *out++ = c->mark;
    }
    return out;
}
/* Where crossfeed's four numbers are heading, for this piece. */
static inline void conv_ways(const conv *c, double to[4])
{
    double much = pow(10, -c->feed.db / 20);
    to[0] = 1 / (1 + much); to[1] = much / (1 + much);
    to[2] = c->feed.hz > 0 ? exp(-2 * BAE_PI * c->feed.hz / c->out) : 0;
    to[3] = c->feed.hz > 0 ? fmin(c->feed.us * 1e-6 * c->out, CONV_RING - 2) : 0;
}
static inline void conv_cross(conv *c, const double to[4], double s[2])
{
    double glide = 200.0 / c->out, step = 50.0 / c->out;   /* 5 ms, and 20 ms to fade in or out */
    if (c->fade == 0) { memcpy(c->way, to, sizeof c->way); memset(c->low, 0, sizeof c->low); memset(c->ring, 0, sizeof c->ring); }
    c->fade = c->fed ? fmin(c->fade + step, 1) : fmax(c->fade - step, 0);
    if (c->fed) for (int k = 0; k < 4; k++) c->way[k] += (to[k] - c->way[k]) * glide;
    c->place = (c->place + 1) % CONV_RING;
    for (int e = 0; e < 2; e++) {
        c->low[e] = (1 - c->way[2]) * s[e] + c->way[2] * c->low[e];
        if (fabs(c->low[e]) < 1e-15) c->low[e] = 0;   /* so that silence is silence again */
        c->ring[e][c->place] = c->low[e];
    }
    double at = c->place + CONV_RING - c->way[3], part = at - floor(at), other[2];
    uint32_t i = (uint32_t)at;
    for (int e = 0; e < 2; e++) other[e] = c->ring[e][i % CONV_RING] * (1 - part) + (part > 0 ? c->ring[e][(i + 1) % CONV_RING] * part : 0);
    double l = c->way[0] * s[0] + c->way[1] * other[1], r = c->way[0] * s[1] + c->way[1] * other[0];
    s[0] += c->fade * (l - s[0]); s[1] += c->fade * (r - s[1]);
}
/* conv_need(n) frames in, n out. gain: the volume, which gets there in 20 ms, so that it doesn't click. */
static inline void conv_run(conv *c, const uint8_t *in, uint32_t fresh, uint8_t *out, uint32_t n, double gain)
{
    uint32_t b = frame_bytes(c->p) / 2, w = frame_bytes(c->q) / 2, at = 0;
    int left = c->p == ETA_PHYS_S24_4 ? 8 : 32 - 8 * (int)b;
    double top = w == 2 ? 32768 : 8388608, step = 50.0 / c->out, ways[4];
    if (c->gain < 0) { c->gain = gain; if (c->fed) { c->fade = 1; conv_ways(c, c->way); } }   /* a song starts with what is set */
    conv_ways(c, ways);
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
        if (c->gain != gain) c->gain = fabs(gain - c->gain) <= step ? gain : c->gain + (gain > c->gain ? step : -step);
        s[0] *= c->gain; s[1] *= c->gain;
        if (c->fed || c->fade > 0) conv_cross(c, ways, s);
        bool as_is = c->whole && c->gain == 1 && c->fade == 0;
        c->still = s[0] == 0 && s[1] == 0 ? c->still + (c->still < 1u << 30) : 0;
        if (c->dsd) out = conv_dop(c, s, out);
        else for (int e = 0; e < 2; e++) {
            double v = s[e] * top;
            if (!as_is && c->still < 1000) v += conv_dice(c) - conv_dice(c);   /* the dither, two dice: what rounding does is then noise that doesn't follow the music. None in long silence */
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
