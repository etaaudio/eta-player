/* What can be set in BAE's Tone, in BAE's words and steps: both players' DSP windows draw this list. Header-only and portable: tests/bae_test.c. SPDX-License-Identifier: MIT */
#ifndef CONTROLS_H
#define CONTROLS_H
#include <math.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdio.h>
#include <string.h>
#include "bae_ffi.h"

typedef enum { BAE_SWITCH, BAE_CHOICE, BAE_SLIDER, BAE_HZ } bae_kind;   /* HZ: a slider whose octaves are equally wide */
typedef struct {
    const char *group, *name;
    bae_kind kind;
    size_t at;              /* in bae_settings: a byte for a switch or a choice, else a float */
    double from, to, step;  /* as shown; a choice: 0 to the last */
    double by;              /* shown = kept * by */
    const char *unit;       /* or a choice's words, with | between */
    size_t when; int is;    /* shown only when this byte has this value; -1: any but 0. The first one of a group that is a switch hides the rest too */
} bae_control;

#define BAE_AT(f) offsetof(bae_settings, f)
#define BAE_ALWAYS ((size_t)-1), 0
#define BAE_SHAPES "Off|Soft|Hard|Asymmetric|Gentle|300B|845|6SN7|12AU7|Tape|Vinyl"
#define BAE_BAND(name, i) \
    { "Saturator", name, BAE_CHOICE, BAE_AT(band_shape) + i, 0, 10, 1, 1, BAE_SHAPES, BAE_ALWAYS }, \
    { "Saturator", name " Drive", BAE_SLIDER, BAE_AT(band_drive) + 4 * i, 0, 12, 0.5, 1, "dB", BAE_AT(band_shape) + i, -1 }, \
    { "Saturator", name " Mix", BAE_SLIDER, BAE_AT(band_mix) + 4 * i, 0, 100, 1, 100, "%", BAE_AT(band_shape) + i, -1 }
/* The i-th, or NULL after the last. Those of a group follow each other. */
static inline const bae_control *bae_control_at(int i)
{
    static const bae_control ALL[] = {
        { "B-Mode", "B-Mode", BAE_SWITCH, BAE_AT(bmode), 0, 1, 1, 1, "", BAE_ALWAYS },
        { "B-Mode", "Kind", BAE_CHOICE, BAE_AT(bell), 0, 1, 1, 1, "Shelf|Notch", BAE_ALWAYS },
        { "B-Mode", "Below", BAE_HZ, BAE_AT(bmode_hz), 5, 500, 1, 1, "Hz", BAE_AT(bell), 0 },
        { "B-Mode", "Bass", BAE_SLIDER, BAE_AT(bmode_db), -12, 12, 1, 1, "dB", BAE_AT(bell), 0 },
        { "B-Mode", "Frequency", BAE_HZ, BAE_AT(bell_hz), 10, 40000, 1, 1, "Hz", BAE_AT(bell), 1 },
        { "B-Mode", "Gain", BAE_SLIDER, BAE_AT(bell_db), -10, 10, 0.5, 1, "dB", BAE_AT(bell), 1 },
        { "B-Mode", "Q", BAE_SLIDER, BAE_AT(bell_q), 0.1, 20, 0.1, 1, "", BAE_AT(bell), 1 },
        { "Harmonics", "Harmonics", BAE_SWITCH, BAE_AT(harm_kind), 0, 1, 1, 1, "", BAE_ALWAYS },
        { "Harmonics", "Model", BAE_CHOICE, BAE_AT(harm_index), 0, 5, 1, 1, "300B|845|6SN7|12AU7|Tape|Vinyl", BAE_ALWAYS },
        { "Harmonics", "Drive", BAE_SLIDER, BAE_AT(drive_db), 0, 12, 0.5, 1, "dB", BAE_ALWAYS },
        { "Harmonics", "Mix", BAE_SLIDER, BAE_AT(mix), 0, 100, 1, 100, "%", BAE_ALWAYS },
        { "Saturator", "Saturator", BAE_SWITCH, BAE_AT(sat_on), 0, 1, 1, 1, "", BAE_ALWAYS },
        { "Saturator", "Through", BAE_CHOICE, BAE_AT(sat_through), 0, 2, 1, 1, "Stereo|Mid|Side", BAE_ALWAYS },
        { "Saturator", "Bass Up To", BAE_HZ, BAE_AT(xo), 60, 1000, 10, 1, "Hz", BAE_ALWAYS },
        { "Saturator", "Treble From", BAE_HZ, BAE_AT(xo) + 4, 1000, 10000, 100, 1, "Hz", BAE_ALWAYS },
        BAE_BAND("Bass", 0), BAE_BAND("Mid", 1), BAE_BAND("Treble", 2),
        { "Convolution", "Convolution", BAE_SWITCH, BAE_AT(conv_on), 0, 1, 1, 1, "", BAE_ALWAYS },   /* the window has the file's button after it */
        { "Convolution", "Mix", BAE_SLIDER, BAE_AT(conv_mix), 0, 100, 1, 100, "%", BAE_ALWAYS },
        { "Convolution", "Output Trim", BAE_SLIDER, BAE_AT(conv_trim), -24, 12, 0.5, 1, "dB", BAE_ALWAYS },
        { "Convolution", "Wet Delay", BAE_SLIDER, BAE_AT(conv_delay), 0, 50, 1, 1, "ms", BAE_ALWAYS },
        { "Convolution", "Length", BAE_SLIDER, BAE_AT(conv_length), 10, 100, 1, 100, "%", BAE_ALWAYS },
        { "Convolution", "Channels", BAE_CHOICE, BAE_AT(conv_channels), 0, 3, 1, 1, "As in the File|Left to Both|Right to Both|Swapped", BAE_ALWAYS },
        { "Convolution", "Normalize", BAE_CHOICE, BAE_AT(conv_norm), 0, 1, 1, 1, "Off|On", BAE_ALWAYS },
        { "Output", "Gain", BAE_SLIDER, BAE_AT(gain_db), -20, 20, 0.5, 1, "dB", BAE_ALWAYS },
        { "Output", "Peak Guard", BAE_CHOICE, BAE_AT(guard), 0, 2, 1, 1, "Off|Limiter|Gain Limit", BAE_ALWAYS },
    };
    return i >= 0 && i < (int)(sizeof ALL / sizeof *ALL) ? &ALL[i] : NULL;
}
static inline double bae_get(const bae_settings *s, const bae_control *c)
{
    const char *p = (const char *)s + c->at;
    float f;
    if (c->kind <= BAE_CHOICE) return *(const uint8_t *)p;
    memcpy(&f, p, sizeof f);
    return f * c->by;
}
/* To the nearest step in its range. */
static inline void bae_put(bae_settings *s, const bae_control *c, double v)
{
    char *p = (char *)s + c->at;
    double step = c->kind == BAE_HZ && v >= 1000 ? fmax(c->step, 10) : c->step;
    v = fmax(c->from, fmin(c->to, round(v / step) * step));
    if (c->kind <= BAE_CHOICE) *(uint8_t *)p = (uint8_t)v;
    else { float f = (float)(v / c->by); memcpy(p, &f, sizeof f); }
    if (s->xo[1] < 2 * s->xo[0]) { if (c->at == BAE_AT(xo)) s->xo[1] = 2 * s->xo[0]; else s->xo[0] = floorf(s->xo[1] / 20) * 10; }   /* the bands keep an octave between them */
}
/* What a preset link says in place of what is set. It has neither the gain nor Convolution: those stay. */
static inline void bae_take(bae_settings *s, const bae_settings *preset)
{
    bae_settings was = *s;
    *s = *preset;
    s->gain_db = was.gain_db;
    s->conv_on = was.conv_on; s->conv_channels = was.conv_channels; s->conv_norm = was.conv_norm;
    s->conv_mix = was.conv_mix; s->conv_trim = was.conv_trim; s->conv_delay = was.conv_delay; s->conv_length = was.conv_length;
}
/* On its slider, 0 to 1, and back. */
static inline double bae_place(const bae_control *c, double v) { double p = c->kind == BAE_HZ ? log(v / c->from) / log(c->to / c->from) : (v - c->from) / (c->to - c->from); return fmax(0, fmin(1, p)); }
static inline double bae_from_place(const bae_control *c, double p) { return c->kind == BAE_HZ ? c->from * pow(c->to / c->from, p) : c->from + p * (c->to - c->from); }
static inline bool bae_shown(const bae_settings *s, int i)
{
    const bae_control *c = bae_control_at(i);
    int first = i;
    while (first > 0 && !strcmp(bae_control_at(first - 1)->group, c->group)) first--;
    if (first < i && bae_control_at(first)->kind == BAE_SWITCH && bae_get(s, bae_control_at(first)) == 0) return false;
    if (c->when == (size_t)-1) return true;
    uint8_t is = *((const uint8_t *)s + c->when);
    return c->is < 0 ? is != 0 : is == c->is;
}
/* Word i of a choice, in UTF-8. false: there is none. */
static inline bool bae_word(const bae_control *c, int i, char *out, size_t cap)
{
    const char *w = c->unit;
    if (c->kind != BAE_CHOICE || i < 0) return false;
    for (; i && w; i--) { w = strchr(w, '|'); if (w) w++; }
    if (!w) return false;
    snprintf(out, cap, "%.*s", (int)strcspn(w, "|"), w);
    return true;
}
/* What it is set to, in words. */
static inline const char *bae_says(const bae_settings *s, const bae_control *c, char *out, size_t cap)
{
    double v = bae_get(s, c);
    if (c->kind == BAE_SWITCH) snprintf(out, cap, "%s", v != 0 ? "On" : "Off");
    else if (c->kind == BAE_CHOICE) { if (!bae_word(c, (int)v, out, cap)) snprintf(out, cap, "?"); }
    else if (c->kind == BAE_HZ && v >= 1000) snprintf(out, cap, "%.4g kHz", v / 1000);
    else snprintf(out, cap, "%s%.4g%s%s", v < 0 ? "\xE2\x88\x92" : v > 0 && c->from < 0 ? "+" : "", fabs(v), c->unit[0] ? " " : "", c->unit);
    return out;
}
#endif
