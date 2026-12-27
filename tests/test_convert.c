/* The converter for outputs that can't take a song, windows/convert.h: what it asks for, that tones stay as they are and no others come, and the dither.
 * SPDX-License-Identifier: MIT */
#include "../windows/convert.h"
#include <assert.h>
#include <stdio.h>
#define PI 3.14159265358979323846

static void put(uint8_t *b, eta_phys p, double v) { int n = (int)frame_bytes(p) / 2; int32_t y = (int32_t)lrint(v * (n == 2 ? 32768.0 : n == 3 ? 8388608.0 : 2147483648.0)); for (int k = 0; k < n; k++) b[k] = (uint8_t)((uint32_t)y >> 8 * k); }
static double value(const uint8_t *b, eta_phys q) { int n = (int)frame_bytes(q) / 2; uint32_t u = 0; for (int k = 0; k < n; k++) u |= (uint32_t)b[k] << (32 - 8 * n + 8 * k); return (int32_t)u / 2147483648.0; }

/* A tone (left: f, right: silence or the same) through it, in pieces of odd sizes. */
static double *tone(eta_phys p, uint32_t in, eta_phys q, uint32_t out, double f, double level, uint32_t n)
{
    conv c;
    assert(conv_open(&c, p, in, q, out));
    double *y = malloc(n * sizeof *y);
    uint8_t *o = malloc(CONV_PIECE * 8);
    uint64_t from = 0;
    for (uint32_t at = 0, k = 1; at < n; k = k * 7 % 509 + 1) {
        uint32_t m = k < n - at ? k : n - at, need = conv_need(&c, m), b = frame_bytes(p) / 2;
        for (uint32_t i = 0; i < need; i++, from++) { put(c.raw + 2 * b * i, p, level * sin(2 * PI * f * (double)from / in)); put(c.raw + 2 * b * i + b, p, 0); }
        conv_run(&c, c.raw, need, o, m);
        for (uint32_t i = 0; i < m; i++) y[at + i] = value(o + i * frame_bytes(q), q);
        at += m;
    }
    conv_close(&c);
    free(o);
    return y;
}
/* How loud f is in y, its start put aside; *rest: all else. */
static double loud(const double *y, uint32_t n, double f, uint32_t rate, double *rest)
{
    double s = 0, c = 0, e = 0, ss = 0, cc = 0, sc = 0;
    for (uint32_t i = n / 4; i < n; i++) { double a = sin(2 * PI * f * i / rate), b = cos(2 * PI * f * i / rate); s += y[i] * a; c += y[i] * b; ss += a * a; cc += b * b; sc += a * b; }
    double d = ss * cc - sc * sc, A = (s * cc - c * sc) / d, B = (c * ss - s * sc) / d;
    for (uint32_t i = n / 4; i < n; i++) { double r = y[i] - A * sin(2 * PI * f * i / rate) - B * cos(2 * PI * f * i / rate); e += r * r; }
    if (rest) *rest = sqrt(2 * e / (n - n / 4));
    return hypot(A, B);
}
static double db(double x) { return 20 * log10(x + 1e-30); }

static uint32_t best(uint32_t song, const uint32_t *has, bool deep, eta_phys *q)   /* what an output with these rates gets */
{
    uint32_t r;
    for (int i = 0; conv_try(song, i, q, &r); i++) for (const uint32_t *h = has; *h; h++) if (*h == r && (deep || *q == ETA_PHYS_S16)) return r;
    return 0;
}

int main(void)
{
    eta_phys q;
    const uint32_t both[] = { 44100, 48000, 0 }, usb[] = { 44100, 48000, 88200, 96000, 0 }, tv[] = { 48000, 96000, 192000, 0 }, old[] = { 8000, 0 };
    assert(best(96000, both, true, &q) == 48000 && q == ETA_PHYS_S24_3 && best(96000, both, false, &q) == 48000 && q == ETA_PHYS_S16);
    assert(best(88200, both, true, &q) == 44100 && best(192000, usb, true, &q) == 96000 && best(176400, usb, true, &q) == 88200 && best(352800, both, true, &q) == 44100);
    assert(best(44100, tv, true, &q) == 48000 && best(88200, tv, true, &q) == 96000 && best(176400, tv, true, &q) == 192000 && best(22050, both, true, &q) == 44100);
    assert(best(44100, both, false, &q) == 44100 && q == ETA_PHYS_S16 && !best(44100, old, true, &q));

    const uint32_t R[][2] = { { 44100, 48000 }, { 48000, 44100 }, { 96000, 48000 }, { 192000, 44100 }, { 44100, 192000 }, { 384000, 44100 }, { 22050, 48000 } };
    for (size_t i = 0; i < sizeof R / sizeof *R; i++) {
        uint32_t in = R[i][0], out = R[i][1], n = out / 4, low = in < out ? in : out;
        double worst = 0, hum = 0, rest, top = 0.45 * low;
        const double F[] = { 100, 997, top / 2, top };
        for (int k = 0; k < 4; k++) {
            double *y = tone(ETA_PHYS_S24_3, in, ETA_PHYS_S24_3, out, F[k], 0.5, n), d = fabs(db(loud(y, n, F[k], out, &rest) / 0.5));
            if (d > worst) worst = d;
            if (rest > hum) hum = rest;
            free(y);
        }
        double back = -999;
        if (out < in) {   /* what the new rate can't hold must be gone, not come back lower */
            double f = out * 0.52, *y = tone(ETA_PHYS_S24_3, in, ETA_PHYS_S24_3, out, f, 0.5, n), e = 0;
            for (uint32_t k = n / 4; k < n; k++) e += y[k] * y[k];
            back = db(sqrt(2 * e / (n - n / 4)) / 0.5);
            free(y);
            assert(back < -110);
        }
        printf("     %6u -> %6u: level within %.4f dB, everything else %.0f dB, above the new rate %.0f dB\n", in, out, worst, db(hum / 0.5), back);
        assert(worst < 0.01 && db(hum / 0.5) < -110);
    }
    puts("ok   convert: tones stay as they are, and no others come");

    /* 24 to 16 bits: a tone smaller than one step of 16 bits is still there, and no overtones */
    double level = 0.6 / 32768, rest;
    uint32_t n = 441000;
    double *y = tone(ETA_PHYS_S24_3, 44100, ETA_PHYS_S16, 44100, 1000, level, n), third = loud(y, n, 3000, 44100, NULL);
    double l = loud(y, n, 1000, 44100, &rest);
    printf("     a tone of 0.6 steps: %.2f dB off, its third overtone %.0f dB, noise %.0f dB of full scale\n", db(l / level), db(third / level), db(rest));
    assert(fabs(db(l / level)) < 0.3 && db(third / level) < -35 && db(rest) > -97 && db(rest) < -91);
    free(y);
    y = tone(ETA_PHYS_S16, 44100, ETA_PHYS_S16, 48000, 0, 0.5, 9000);   /* a tone of 0 Hz is silence */
    for (uint32_t i = 1100; i < 9000; i++) assert(y[i] == 0);
    free(y);
    y = tone(ETA_PHYS_S32, 48000, ETA_PHYS_S24_3, 48000, 440, 0.9999999, 48000);   /* the loudest doesn't turn over */
    double *z = tone(ETA_PHYS_S16, 44100, ETA_PHYS_S16, 48000, 440, 0.99996, 48000);
    for (uint32_t i = 200; i < 48000; i++) assert(fabs(y[i] - 0.9999999 * sin(2 * PI * 440 * i / 48000)) < 1e-6 && fabs(z[i] - 0.99996 * sin(2 * PI * 440 * i / 48000)) < 1e-3);
    free(y); free(z);
    conv c;
    assert(!conv_open(&c, ETA_PHYS_DSD32, 88200, ETA_PHYS_S24_3, 44100) && !conv_open(&c, ETA_PHYS_S16, 44101, ETA_PHYS_S24_3, 768000));
    puts("ok   convert: fewer bits with dither, silence stays silent, and the loudest stays whole");
}
