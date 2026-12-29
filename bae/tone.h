/* BAE's Tone in the player: the add-on's library (addon.c loads it) on the way to one of this computer's own outputs, and the player's own guard after it, which trusts
 * nothing the library says. windows/convert.h runs it; both players use it. Header-only and portable: tests/bae_test.c. SPDX-License-Identifier: MIT
 *
 * What is heard is one source: a build (a Dsp for one rate with one set of settings), or the dry sound. Every change is a new source: it runs unheard for 50 ms, then
 * is faded in over 30 ms. Dry, not one sample is touched.
 * bae_run is for the thread that makes the sound: no memory, no locks. All others are for one thread at a time: the players lock around them. */
#ifndef TONE_H
#define TONE_H
#include <math.h>
#include <stdatomic.h>
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>
#include "bae_addon.h"

enum { BAE_PIECE = 512 };   /* frames at a time */
#define BAE_CEILING 0.966   /* -0.3 dBFS and a little, for the rounding after it */
#define BAE_WILD 1000.0     /* 60 dB above full scale: no setting of BAE's gets there */

/* ---- the guard ---- */

typedef struct { double rate, pole, up, gain, x[2], y[2]; } bae_guard;
static inline bae_guard bae_guard_new(double rate) { return (bae_guard){ .rate = rate, .pole = exp(-2 * 3.14159265358979323846 * 3 / rate), .up = 1 - exp(-1 / (0.2 * rate)), .gain = 1 }; }
/* One frame: no DC (a high-pass at 3 Hz) and no peak above the ceiling (down at once, up again in 0.2 s). false: that is no sound.
 * ponytail: without looking ahead, as BAE's own limiter comes first and holds the same ceiling; look ahead if somebody hears this one with that one off. */
static inline bool bae_guard_frame(bae_guard *g, double s[2])
{
    if (!(fabs(s[0]) < BAE_WILD && fabs(s[1]) < BAE_WILD)) return false;   /* NaN too */
    for (int e = 0; e < 2; e++) {
        double y = s[e] - g->x[e] + g->pole * g->y[e];
        g->x[e] = s[e];
        s[e] = g->y[e] = fabs(y) < 1e-15 ? 0 : y;
    }
    double peak = fmax(fabs(s[0]), fabs(s[1]));
    g->gain = fmin(g->gain + (1 - g->gain) * g->up, peak > BAE_CEILING ? BAE_CEILING / peak : 1);
    s[0] *= g->gain; s[1] *= g->gain;
    return true;
}

/* ---- the sources ---- */

typedef struct {   /* what the player calls in the library */
    void *file;
    __typeof__(bae_addon_api) *api;
    __typeof__(bae_dsp_new_ir) *dsp_new;
    __typeof__(bae_dsp_tail) *dsp_tail;
    __typeof__(bae_dsp_process) *dsp_process;
    __typeof__(bae_dsp_free) *dsp_free;
    __typeof__(bae_ir_parse) *ir_parse;
    __typeof__(bae_ir_info) *ir_info;
    __typeof__(bae_ir_free) *ir_free;
    __typeof__(bae_preset_parse) *preset_parse;
    __typeof__(bae_preset_format) *preset_format;
} bae_lib;

typedef struct bae_build {
    Dsp *dsp;               /* NULL: the dry sound, asked for in place of a build */
    uint32_t still, rest;   /* frames of silence so far, and after how many nothing sounds on */
    bae_guard guard;
    float l[BAE_PIECE], r[BAE_PIECE];
    struct bae_build *more; /* among those to free */
} bae_build;

typedef struct {
    /* the sound's thread */
    bae_build *now, *next;  /* now NULL: dry */
    uint32_t warm, fade;    /* frames next still runs unheard, and then fades */
    uint32_t ease;          /* after a library that went wrong: frames until the dry sound has taken over from the last value heard, left */
    double left[2], last[2];
    /* both */
    _Atomic(bae_build *) pending, spent;
    atomic_bool wrong;      /* the library gave something that is no sound */
    atomic_uint tail;       /* frames that still sound after the song, in the last build: the response, and what it is late by. 0 when off */
    /* the others */
    atomic_bool on;
    bool failed;            /* it was turned off because of that */
    uint32_t rate;          /* 0: nothing plays through it */
    int made;               /* builds of the library that aren't freed yet */
    bae_settings s;
    bae_ir *ir;
    char ir_path[1024 * 3];
    bae_lib lib;
} bae_tone;

/* What the player leaves out of BAE: its crossfeed, as the player has its own. After every place that settings come from. */
static inline void bae_own(bae_settings *s) { s->feed = BAE_FEED_OFF; s->os = BAE_OS_AUTO; }
/* The first settings: BAE's own defaults (its preset links'), no effect on and the peak guard on. */
static inline bae_settings bae_first(void)
{
    bae_settings s;
    memset(&s, 0, sizeof s);
    s.bmode_hz = 20; s.bmode_db = 12; s.mix = 1; s.old_hp_hz = 150; s.feed_db = 6; s.feed_hz = 700; s.feed_us = 280; s.feed_res = 6; s.guard = 1;
    s.bell_hz = 1000; s.bell_db = -6; s.bell_q = 2; s.band_shape[0] = BAE_SHAPE_ASYM; s.band_shape[1] = BAE_SHAPE_SOFT; s.xo[0] = 250; s.xo[1] = 2500;
    s.band_drive[0] = 6; s.band_drive[1] = 3; s.conv_norm = 1; s.conv_mix = 1; s.conv_length = 1;
    for (int i = 0; i < 7; i++) s.order[i] = (uint8_t)i;
    for (int i = 0; i < 3; i++) s.band_mix[i] = 1;
    bae_own(&s);
    return s;
}

static inline void bae_free(bae_tone *t, bae_build *b)
{
    while (b) { bae_build *more = b->more; if (b->dsp) { t->lib.dsp_free(b->dsp); t->made--; } free(b); b = more; }
}
/* NULL: these settings aren't valid, or there is no memory. */
static inline bae_build *bae_make(bae_tone *t, uint32_t rate)
{
    bae_build *b = calloc(1, sizeof *b);
    if (!b) return NULL;
    if (!(b->dsp = t->lib.dsp_new((float)rate, &t->s, t->ir))) { free(b); return NULL; }
    t->made++;
    uint32_t tail = t->lib.dsp_tail(b->dsp);
    b->rest = rate + tail;
    t->tail = tail + rate / 50;
    b->guard = bae_guard_new(rate);
    return b;
}
/* Nothing plays through it any more: the sound's thread has ended. */
static inline void bae_close(bae_tone *t)
{
    bae_free(t, t->now); bae_free(t, t->next); bae_free(t, atomic_exchange(&t->pending, NULL)); bae_free(t, atomic_exchange(&t->spent, NULL));
    t->now = t->next = NULL;
    t->warm = t->fade = t->ease = t->rate = 0;
    t->last[0] = t->last[1] = 0;
}
/* A stream begins, with what is set: its thread hasn't started yet. */
static inline void bae_open(bae_tone *t, uint32_t rate)
{
    bae_close(t);
    t->rate = rate;
    if (t->on) t->now = bae_make(t, rate);
}
/* These settings from now on (bae_own is done here), or off: NULL. false: they aren't valid, and it stays as it was. */
static inline bool bae_set(bae_tone *t, const bae_settings *s)
{
    bae_build *b;
    if (s) {
        bae_settings was = t->s;
        t->s = *s;
        bae_own(&t->s);
        if (!(b = bae_make(t, t->rate ? t->rate : 48000))) { t->s = was; return false; }
        t->failed = false;
    } else if (!(b = calloc(1, sizeof *b))) return false;
    bae_free(t, atomic_exchange(&t->spent, NULL));
    if (!(t->on = s != NULL)) t->tail = 0;
    if (t->rate) b = atomic_exchange(&t->pending, b);   /* one that was never heard comes back */
    bae_free(t, b);
    return true;
}
/* Now and then: frees what was heard, and turns it off after a library went wrong (failed: it has). true: the library can be unloaded. */
static inline bool bae_tidy(bae_tone *t)
{
    if (atomic_exchange(&t->wrong, false)) { bae_set(t, NULL); t->on = false; t->failed = true; }
    bae_free(t, atomic_exchange(&t->spent, NULL));
    return !t->on && !t->made;
}

/* ---- the sound's thread ---- */

static inline void bae_spend(bae_tone *t, bae_build *b)
{
    if (!b) return;
    b->more = atomic_load(&t->spent);
    while (!atomic_compare_exchange_weak(&t->spent, &b->more, b)) {}
}
/* Numbers too small to hear are 0 in the library: its filters would slow a PC down with them in silence. What was set before comes back. */
#if defined(__x86_64__)
#include <xmmintrin.h>
static inline uint64_t bae_tiny(void) { uint32_t was = _mm_getcsr(); _mm_setcsr(was | 0x8040); return was; }
static inline void bae_tiny_back(uint64_t was) { _mm_setcsr((uint32_t)was); }
#elif defined(__aarch64__)
static inline uint64_t bae_tiny(void) { uint64_t was; __asm__ volatile("mrs %0, fpcr" : "=r"(was)); __asm__ volatile("msr fpcr, %0" : : "r"(was | 1ull << 24)); return was; }
static inline void bae_tiny_back(uint64_t was) { __asm__ volatile("msr fpcr, %0" : : "r"(was)); }
#else
static inline uint64_t bae_tiny(void) { return 0; }
static inline void bae_tiny_back(uint64_t was) { (void)was; }
#endif
static inline void bae_wet(bae_tone *t, bae_build *b, const double *v, uint32_t n)
{
    if (!b || !b->dsp) return;
    for (uint32_t i = 0; i < n; i++) { b->l[i] = (float)v[2 * i]; b->r[i] = (float)v[2 * i + 1]; }
    uint64_t was = bae_tiny();
    t->lib.dsp_process(b->dsp, b->l, b->r, n);
    bae_tiny_back(was);
}
/* Frame i of a source. false: that is no sound. */
static inline bool bae_frame(bae_build *b, const double *v, uint32_t i, double s[2])
{
    s[0] = v[2 * i]; s[1] = v[2 * i + 1];
    if (!b || !b->dsp) return true;
    b->still = s[0] == 0 && s[1] == 0 ? b->still + (b->still < 1u << 30) : 0;
    s[0] = b->l[i]; s[1] = b->r[i];
    if (!bae_guard_frame(&b->guard, s)) return false;
    if (b->still > b->rest) {   /* silence is silence again, in 0.1 s: a narrow bell may still ring */
        double w = fmax(0, 1 - (b->still - b->rest) / (0.1 * b->guard.rate));
        s[0] *= w; s[1] *= w;
    }
    return true;
}
/* n frames (at most BAE_PIECE), left and right in turn. whole[i]: that frame is as it was; false after a change here. */
static inline void bae_run(bae_tone *t, double *v, bool *whole, uint32_t n)
{
    if (!t->rate) return;
    const uint32_t len = t->rate * 3 / 100;
    if (!t->next && atomic_load_explicit(&t->pending, memory_order_relaxed) && (t->next = atomic_exchange(&t->pending, NULL))) {
        if (!t->next->dsp && !t->now) { bae_spend(t, t->next); t->next = NULL; }   /* dry already */
        else { t->warm = t->next->dsp ? t->rate / 20 : 0; t->fade = len; }
    }
    if (!t->now && !t->next && !t->ease) return;
    if (!t->now && !t->ease) { t->last[0] = v[0]; t->last[1] = v[1]; }   /* dry until here */
    bae_wet(t, t->now, v, n); bae_wet(t, t->next, v, n);
    for (uint32_t i = 0; i < n; i++) {
        double a[2], b[2];
        bool fine = bae_frame(t->now, v, i, a) && (!t->next || bae_frame(t->next, v, i, b)), dry = !t->now;
        if (!fine) {   /* from what was heard last over to the dry sound, without a jump, and never again until it is turned on anew */
            bae_spend(t, t->now); bae_spend(t, t->next);
            t->now = t->next = NULL;
            t->ease = len;
            for (int e = 0; e < 2; e++) { a[e] = v[2 * i + (uint32_t)e]; t->left[e] = t->last[e]; }
            dry = true;
            atomic_store(&t->wrong, true);
        } else if (t->next && t->warm) t->warm--;
        else if (t->next) {
            double w = 1 - (double)t->fade / len;
            if (t->fade) t->fade--;
            dry = w >= 1 && !t->next->dsp;
            for (int e = 0; e < 2; e++) a[e] = w >= 1 ? b[e] : a[e] + w * (b[e] - a[e]);
        }
        if (t->ease) {
            double w = (double)t->ease-- / len;
            for (int e = 0; e < 2; e++) a[e] += w * (t->left[e] - a[e]);
            dry = false;
        }
        whole[i] = whole[i] && dry;
        for (int e = 0; e < 2; e++) v[2 * i + (uint32_t)e] = t->last[e] = a[e];
    }
    if (t->next && !t->warm && !t->fade) {   /* fade 0: the last frame was next's alone, or is by the next piece */
        bae_spend(t, t->now);
        t->now = t->next; t->next = NULL;
        if (!t->now->dsp) { bae_spend(t, t->now); t->now = NULL; }
    }
}
#endif
