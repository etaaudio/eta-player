/* The colour the album that plays glows in: its cover's other colour. Plain C, the same on every system. Colours are red, green and blue, 0 to 1. */
#ifndef GLOW_H
#define GLOW_H
#include <math.h>
#include <stdbool.h>
#include <stdint.h>

/* The cover's other colour: of the hues at least 60 degrees from its main one the one there is most of, made as strong as light has to be. False: none that counts.
 * It is always chosen from GLOW_SIDE x GLOW_SIDE pixels, since another size could tip the scales: the cover's middle square, shrunk by averaging, what eta_look is given for a square cover.
 * px: that square, side x side pixels of 4 bytes, `row` bytes from one line to the next; it is shrunk here if it is larger. red: where in them red is, 0 or 2, as for eta_look.
 * main: the cover's main hue as the library keeps it (eta_look's, the one that color: finds), not the background's: 0 to 1; below 0: none, and every hue counts; 2: the library doesn't
 * know it yet, and it is judged from these pixels as eta_look does, and written there. */
enum { GLOW_SIDE = 24 };
static inline bool glow_second(const uint8_t *px, int side, int row, int red, double *main, float out[3])
{
    enum { BINS = 36 };
    double w[BINS] = { 0 }, sum[BINS][3] = { { 0 } }, vivid[12] = { 0 }, turn[12] = { 0 }, best = 0, step = (double)side / GLOW_SIDE;
    int at = -1, coloured = 0, n = GLOW_SIDE * GLOW_SIDE;
    for (int y = 0; y < GLOW_SIDE; y++) for (int x = 0; x < GLOW_SIDE; x++) {
        double c[3] = { 0 }, top = y * step, left = x * step;
        for (int j = (int)top; j < side && j < top + step - 1e-6; j++) for (int i = (int)left; i < side && i < left + step - 1e-6; i++) {   /* each pixel as far as it lies in this one */
            double part = (fmin(j + 1, top + step) - fmax(j, top)) * (fmin(i + 1, left + step) - fmax(i, left)) / (step * step);
            const uint8_t *q = px + j * row + 4 * i;
            c[0] += part * q[red]; c[1] += part * q[1]; c[2] += part * q[2 - red];
        }
        for (int i = 0; i < 3; i++) c[i] = floor(c[i] + 0.5) / 255;
        double hi = fmax(c[0], fmax(c[1], c[2])), span = hi - fmin(c[0], fmin(c[1], c[2]));
        coloured += span > 30.5 / 255;
        if (span <= 0.12) continue;
        double h = (hi == c[0] ? fmod((c[1] - c[2]) / span + 6, 6) : hi == c[1] ? (c[2] - c[0]) / span + 2 : (c[0] - c[1]) / span + 4) / 6, l = fmod(h + 1.0 / 24, 1);
        vivid[(int)(l * 12) % 12] += span * span / hi; turn[(int)(l * 12) % 12] += l * span * span / hi;
        if (span < 0.2) continue;   /* grey, or as good as that */
        int k = (int)(h * BINS) % BINS;
        w[k] += span;
        for (int i = 0; i < 3; i++) sum[k][i] += span * c[i];
    }
    if (*main > 1) {   /* as eta_look does */
        int k = 0;
        for (int i = 1; i < 12; i++) if (vivid[i] > vivid[k]) k = i;
        *main = coloured * 6 < n || vivid[k] <= 0 ? -1 : fmod(turn[k] / vivid[k] - 1.0 / 24 + 1, 1);
    }
    for (int k = 0; k < BINS; k++) {
        double far_ = fabs((k + 0.5) / BINS - *main), all = w[(k + BINS - 1) % BINS] + w[k] + w[(k + 1) % BINS];
        if (*main >= 0 && fmin(far_, 1 - far_) < 1 / 6.0) continue;
        if (all > best) { best = all; at = k; }
    }
    if (at < 0 || best / n < 0.006) return false;   /* 1.5 % of the cover in a colour of 0.4 */
    double m[3] = { 0 };
    for (int d = -1; d < 2; d++) for (int i = 0; i < 3; i++) m[i] += sum[(at + d + BINS) % BINS][i];
    double hi = fmax(m[0], fmax(m[1], m[2])), lo = fmin(m[0], fmin(m[1], m[2])), s = fmax((hi - lo) / hi, 0.65), v = fmax(hi / best, 0.8);
    for (int i = 0; i < 3; i++) out[i] = (float)(v * (1 - s * (hi - m[i]) / (hi - lo)));
    return true;
}

/* ---- which colour on which background ---- */

static inline float glow_light(const float c[3]) { return 0.2126f * powf(c[0], 2.2f) + 0.7152f * powf(c[1], 2.2f) + 0.0722f * powf(c[2], 2.2f); }
static inline void glow_mix(float c[3], const float to[3], float t) { for (int i = 0; i < 3; i++) c[i] += (to[i] - c[i]) * t; }
/* 0 to 1: how nearly c has the hue of what is behind it: from 60 degrees apart to 37. A background with hardly any colour has no hue. */
static inline float glow_alike(const float c[3], const float back[3])
{
    float m = (c[0] + c[1] + c[2]) / 3, n = (back[0] + back[1] + back[2]) / 3, cc = 1e-9f, bb = 1e-9f, cb = 0;
    for (int i = 0; i < 3; i++) { cc += (c[i] - m) * (c[i] - m); bb += (back[i] - n) * (back[i] - n); cb += (c[i] - m) * (back[i] - n); }
    return fmaxf(0, fminf((cb / sqrtf(cc * bb) - 0.5f) / 0.3f, 1)) * fminf(sqrtf(bb) / 0.1f, 1);
}
/* The cover's other colour (NULL: it has none), else the inverse of its main hue (below 0: it has none), else white in dark mode and black in light mode: each gives way to the next as the
 * background nears its hue. back: where the background is going; a glide to the answer in the same time goes along with it. Then as much lighter or darker as it takes for a contrast of 3 to the background. */
static inline void glow_colour(double main, const float *second, const float back[3], bool dark, float out[3])
{
    const float end[3] = { dark, dark, dark };
    float c[3] = { end[0], end[1], end[2] };
    if (main >= 0) {
        for (int i = 0; i < 3; i++) { float k = fmodf(5 - 2 * (float)i + 6 * (float)main, 6); c[i] = 0.15f + 0.595f * fmaxf(0, fminf(fminf(k, 4 - k), 1)); }   /* 1 less the drop's colour: saturation 0.7, brightness 0.85 */
        glow_mix(c, end, glow_alike(c, back));
    }
    if (second) {
        float s[3] = { second[0], second[1], second[2] };
        glow_mix(s, c, glow_alike(second, back));
        for (int i = 0; i < 3; i++) c[i] = s[i];
    }
    float l = glow_light(back) + 0.05f, least = dark ? l * 3 : l / 3, low = 0, high = 1;
    for (int i = 0; i < 16; i++) {   /* the least that will do */
        float t = i ? (low + high) / 2 : 0, m[3] = { c[0], c[1], c[2] };
        glow_mix(m, end, t);
        if (dark ? glow_light(m) + 0.05f >= least : glow_light(m) + 0.05f <= least) { high = t; if (!i) break; } else low = t;
    }
    glow_mix(c, end, high);
    for (int i = 0; i < 3; i++) out[i] = c[i];
}
#endif
