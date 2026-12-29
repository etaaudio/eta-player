/* The BAE add-on in the player (bae/tone.h, controls.h), through the converter as both players run it, with a library of the test's own that does all a library shouldn't:
 * the guard after it, the fades, and that off means that every sample stays as it is. No sound is played. SPDX-License-Identifier: MIT */
#include "../windows/convert.h"
#include "../bae/controls.h"
#include <assert.h>
#include <stdio.h>
#define PI 3.14159265358979323846

/* What the test's library does: its settings' gain says it. */
enum { SAME, OFFSET, LOUD, ONE_SIDED, NOT_A_NUMBER, ENDLESS, WILD, HALF, RINGS, NEVER };
struct Dsp { int what; uint32_t at; };
static int alive, feeds;   /* builds; settings that came with BAE's crossfeed on */
static Dsp *dsp_new(float fs, const bae_settings *s, const bae_ir *ir) { (void)fs; (void)ir; feeds += s->feed != BAE_FEED_OFF; if (s->gain_db < 0) return NULL; Dsp *d = calloc(1, sizeof *d); assert(d); d->what = (int)s->gain_db; alive++; return d; }
static void dsp_free(Dsp *d) { free(d); alive--; }
static uint32_t dsp_tail(const Dsp *d) { (void)d; return 0; }
static float does(Dsp *d, float x)
{
    bool late = d->at > 9000;
    switch (d->what) {
    case OFFSET: return x + 0.3f;
    case LOUD: return 10 * x;
    case ONE_SIDED: return x > 0 ? 4 * x : 0.5f * x;
    case NOT_A_NUMBER: return late ? NAN : 0.8f * x;
    case ENDLESS: return late ? INFINITY : 0.8f * x;
    case WILD: return late ? 1e30f : 0.8f * x;
    case HALF: return 0.5f * x;
    case RINGS: return x + 0.1f * sinf(2 * (float)PI * 10 * (float)d->at / 48000);   /* for ever */
    case NEVER: return NAN;
    }
    return x;
}
static void dsp_process(Dsp *d, float *l, float *r, uint32_t n) { for (uint32_t i = 0; i < n; i++, d->at++) { l[i] = does(d, l[i]); r[i] = does(d, r[i]); } }

enum { RATE = 48000, PIECES = 188, ALL = PIECES * CONV_PIECE };   /* two seconds */
static uint8_t in[ALL * 6], out[ALL * 6];
static bae_tone T;
static conv C;
static bae_settings with(int what) { bae_settings s = bae_first(); s.gain_db = (float)what; s.feed = BAE_FEED_STRONG; return s; }
static void put(uint8_t *b, double v) { int32_t y = (int32_t)lrint(v * 8388607); for (int k = 0; k < 3; k++) b[k] = (uint8_t)((uint32_t)y >> 8 * k); }
static double at(const uint8_t *b, uint32_t i, int e) { b += 6 * i + 3 * (uint32_t)e; return (int32_t)((uint32_t)b[0] << 8 | (uint32_t)b[1] << 16 | (uint32_t)b[2] << 24) / 2147483648.0; }
static void song(double hz, double level, double dc) { for (uint32_t i = 0; i < ALL; i++) for (int e = 0; e < 2; e++) put(in + 6 * i + 3 * e, dc + level * sin(2 * PI * hz * i / RATE)); }
static void start(int what)   /* below 0: off */
{
    memset(&T, 0, sizeof T);
    T.lib = (bae_lib){ .dsp_new = dsp_new, .dsp_free = dsp_free, .dsp_tail = dsp_tail, .dsp_process = dsp_process };
    bae_settings s = with(what < 0 ? 0 : what);
    if (what >= 0) assert(bae_set(&T, &s));
    assert(conv_open(&C, ETA_PHYS_S24_3, RATE, ETA_PHYS_S24_3, RATE));
    bae_open(&T, RATE);
    C.tone = &T;
}
static void play(uint32_t from, uint32_t to) { for (uint32_t p = from; p < to; p++) { assert(conv_need(&C, CONV_PIECE) == CONV_PIECE); conv_run(&C, in + 6 * p * CONV_PIECE, CONV_PIECE, out + 6 * p * CONV_PIECE, CONV_PIECE, 1); } }
static void stop(void) { bae_close(&T); assert(!alive && !T.made); conv_close(&C); }
static double peak(uint32_t from, uint32_t to) { double m = 0; for (uint32_t i = from; i < to; i++) for (int e = 0; e < 2; e++) m = fmax(m, fabs(at(out, i, e))); return m; }
static double mean(uint32_t from, uint32_t to) { double m = 0; for (uint32_t i = from; i < to; i++) m += at(out, i, 0); return m / (to - from); }
static double jump(uint32_t from, uint32_t to) { double m = 0; for (uint32_t i = from + 1; i < to; i++) for (int e = 0; e < 2; e++) m = fmax(m, fabs(at(out, i, e) - at(out, i - 1, e))); return m; }

int main(void)
{
    const double STEP = 2 * PI * 100 / RATE;   /* how far a full tone of 100 Hz goes from one frame to the next */

    /* off: noise at full scale comes out bit by bit, and the library isn't even asked for a build */
    uint32_t x = 1;
    for (uint32_t i = 0; i < sizeof in; i++) { x = x * 1664525 + 1013904223; in[i] = (uint8_t)(x >> 24); }
    start(-1);
    play(0, PIECES);
    assert(!memcmp(in, out, sizeof in) && !alive && bae_tidy(&T));
    /* turned on and off again: from the end of the fade on, bit by bit again; and nothing of the library is left */
    bae_settings s = with(HALF);
    assert(bae_set(&T, &s) && !feeds);
    play(0, 40);
    assert(memcmp(in + 6 * 30 * CONV_PIECE, out + 6 * 30 * CONV_PIECE, 6 * 10 * CONV_PIECE));
    assert(bae_set(&T, NULL));
    play(40, PIECES);
    assert(!memcmp(in + 6 * 43 * CONV_PIECE, out + 6 * 43 * CONV_PIECE, sizeof in - 6 * 43 * CONV_PIECE));   /* 30 ms are under 3 pieces */
    assert(bae_tidy(&T) && !alive);
    stop();
    puts("ok   bae: off, every sample as it was, before it was ever on and after");

    /* no DC, neither from the song, nor from the library, nor from a drive that is stronger on one side */
    song(0, 0, 0.5); start(SAME); play(0, PIECES);
    printf("     DC of 0.5 in: %.6f out\n", mean(ALL / 2, ALL));
    assert(fabs(mean(ALL / 2, ALL)) < 1e-4); stop();
    song(100, 0.2, 0); start(OFFSET); play(0, PIECES);
    assert(fabs(mean(ALL - 48000, ALL)) < 1e-3 && peak(ALL / 2, ALL) > 0.19); stop();
    song(100, 0.2, 0); start(ONE_SIDED); play(0, PIECES);
    printf("     one-sided drive: DC %.6f of a peak of %.3f\n", mean(ALL - 48000, ALL), peak(ALL / 2, ALL));
    assert(fabs(mean(ALL - 48000, ALL)) < 1e-3 && peak(ALL / 2, ALL) > 0.3); stop();
    puts("ok   bae: no DC comes out");

    /* 20 dB too loud, and noise: never above -0.3 dBFS */
    const double MOST = pow(10, -0.3 / 20);
    song(100, 0.9, 0); start(LOUD); play(0, PIECES);
    printf("     20 dB too loud: %.2f dBFS\n", 20 * log10(peak(0, ALL)));
    assert(peak(0, ALL) <= MOST && peak(ALL / 2, ALL) > 0.9); stop();
    for (uint32_t i = 0; i < sizeof in; i++) { x = x * 1664525 + 1013904223; in[i] = (uint8_t)(x >> 24); }
    start(LOUD); play(0, PIECES); assert(peak(0, ALL) <= MOST); stop();
    start(ONE_SIDED); play(0, PIECES); assert(peak(0, ALL) <= MOST); stop();
    puts("ok   bae: no peak above -0.3 dBFS");

    /* what is no sound never gets out: the dry sound goes on, without a jump, and it stays off until it is turned on anew */
    for (int what = NOT_A_NUMBER; what <= WILD; what++) {
        song(100, 0.9, 0); start(what); play(0, PIECES);
        assert(peak(0, ALL) <= 0.9001 + 0.01 && jump(0, ALL) < 1.5 * STEP);
        assert(!memcmp(in + 6 * (ALL / 2), out + 6 * (ALL / 2), sizeof in / 2));
        assert(bae_tidy(&T) && !T.on && T.failed && !alive);
        s = with(HALF);
        assert(bae_set(&T, &s) && T.on && !T.failed);
        play(0, 40);
        assert(peak(30 * CONV_PIECE, 40 * CONV_PIECE) < 0.46);
        stop();
    }
    song(100, 0.9, 0); start(HALF); play(0, 20);   /* on, off, and then a library that is wrong from its first frame */
    assert(bae_set(&T, NULL)); play(20, 47);
    s = with(NEVER); assert(bae_set(&T, &s)); play(47, 80);
    assert(jump(0, 80 * CONV_PIECE) < 1.5 * STEP); stop();
    puts("ok   bae: NaN, Inf and wild values are caught, and the music goes on dry");

    /* on, other settings, off, also in the middle of a fade: no step larger than the tone's own and the fade's */
    song(100, 0.9, 0); start(-1);
    static const int TURNS[] = { HALF, SAME, LOUD, -1, HALF, -1, LOUD, HALF, -1 };
    for (uint32_t p = 0, k = 0; p < PIECES; p++) {
        if (p % 20 == 5 || p % 20 == 7) { int to = TURNS[k++ % 9]; s = with(to); assert(bae_set(&T, to < 0 ? NULL : &s)); bae_tidy(&T); assert(alive <= 4); }
        play(p, p + 1);
    }
    printf("     largest step while it is switched: %.4f, the tone's own %.4f\n", jump(0, ALL), 0.9 * STEP);
    assert(jump(0, ALL) < 2 * 0.9 * STEP);   /* the tone's own, and as much for what is 20 dB too loud and held down */
    stop();
    puts("ok   bae: switching doesn't jump");

    /* silence stays silence, and settings that aren't valid change nothing */
    song(100, 0.5, 0); memset(in + sizeof in / 4, 0, 3 * sizeof in / 4);
    start(OFFSET); play(0, PIECES);
    assert(peak(ALL - CONV_PIECE, ALL) == 0);
    stop();
    song(100, 0, 0); start(RINGS); play(0, PIECES);
    assert(peak(0, ALL / 2) > 0.09 && peak(ALL - CONV_PIECE, ALL) == 0 && jump(0, ALL) < 1.5 * 0.1 * 2 * PI * 10 / RATE);   /* faded, not cut */
    stop(); start(OFFSET);
    assert(T.tail >= RATE / 50);
    s = with(-5);
    assert(!bae_set(&T, &s) && T.on && T.s.gain_db == OFFSET);
    stop();
    puts("ok   bae: silence is silence, and wrong settings are refused");

    /* the controls: each keeps what is put in it, in its range, and says it; the first settings are in every range */
    int n = 0, switches = 0;
    const bae_control *c;
    for (; (c = bae_control_at(n)); n++) {
        char t[40], w[40];
        s = bae_first();
        double first = bae_get(&s, c);
        assert(first >= c->from - 1e-6 && first <= c->to + 1e-6);
        switches += c->kind == BAE_SWITCH;
        if (c->kind == BAE_SWITCH) assert(first == 0);
        bae_put(&s, c, 1e9); assert(fabs(bae_get(&s, c) - c->to) < 1e-4);
        assert(bae_says(&s, c, t, sizeof t)[0] && t[0] != '?');
        if (c->kind == BAE_CHOICE) assert(bae_word(c, (int)c->to, w, sizeof w) && !bae_word(c, (int)c->to + 1, w, sizeof w));
        bae_put(&s, c, -1e9); assert(fabs(bae_get(&s, c) - c->from) < 1e-4);
        for (double p = 0; p <= 1; p += 0.125) assert(fabs(bae_place(c, bae_from_place(c, p)) - p) < 1e-9);
        assert(s.xo[1] >= 2 * s.xo[0] && s.xo[0] >= 60 && s.xo[1] <= 10000);
    }
    s = bae_first();
    int shown = 0, all = 0;
    for (int i = 0; i < n; i++) shown += bae_shown(&s, i);
    assert(switches == 4 && shown == 4 + 2);   /* nothing on: the four switches, gain and the guard */
    for (int i = 0; i < n; i++) if (bae_control_at(i)->kind == BAE_SWITCH) bae_put(&s, bae_control_at(i), 1);
    for (int i = 0; i < n; i++) all += bae_shown(&s, i);
    assert(all == n - 3 - 2);   /* the notch's three while B-Mode is a shelf, and Treble's two while it is off */
    puts("ok   bae: the controls");
    return 0;
}
