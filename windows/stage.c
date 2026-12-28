/* Crossfeed's drawings: where it puts the sound, the resistor, and the icons. As in mac/App/Crossfeed.swift, which has them from BAE Sender (app/BAEPlayer.swift); that copy leads.
 * SPDX-License-Identifier: MPL-2.0
 *
 * The drawings are 300 x 150, the icons 44 x 28, or the same shape in another size. */
#include "app.h"
#include <math.h>

typedef struct { view *v; float x, y, k; } paper;
static D2D1_POINT_2F on_it(const paper *p, double x, double y) { return (D2D1_POINT_2F){ p->x + (float)x * p->k, p->y + (float)y * p->k }; }
/* Pieces of coloured glass: a glow around them, their colour, and the light on their upper edge. */
static void bar(const paper *p, double x, double y, double w, double h, ink c)   /* around x and y */
{
    float k = p->k, W = (float)w * k, H = (float)h * k;
    box b = at(p->x + (float)x * k - W / 2, p->y + (float)y * k - H / 2, W, H);
    for (int i = 3; i > 0; i--) round_box(p->v, at(b.x - (float)i * k, b.y - (float)i * k, W + (float)i * 2 * k, H + (float)i * 2 * k), 99, fade(c, c.a * 0.07f));
    round_box(p->v, b, 99, c);
    round_line(p->v, b, fminf(W, H) / 2, 1, grey(1, 0.4f * c.a));
}
static void wire(const paper *p, const double (*at_)[2], int n, double w, ink c)
{
    D2D1_POINT_2F q[25], up[25];
    for (int i = 0; i < n; i++) { q[i] = on_it(p, at_[i][0], at_[i][1]); up[i] = on_it(p, at_[i][0], at_[i][1] - w * 0.3); }
    for (int i = 3; i > 0; i--) stroke(p->v, q, n, (float)(w + 2 * i) * p->k, fade(c, c.a * 0.07f));
    stroke(p->v, q, n, (float)w * p->k, c);
    stroke(p->v, up, n, (float)w * p->k * 0.12f, grey(1, 0.5f * c.a));
}
static ink calm(void) { return dark ? rgba(0.25f, 0.6f, 1, 1) : rgba(0, 0.42f, 0.9f, 1); }

/* You at the front, the speakers, and the sound in layers behind them. Delay sets the width (through a 630 us head), amount and cutoff how many layers: two for low, four for medium, six for strong. */
void stage_draw(view *v, box b, double db, double hz, double us, bool on)
{
    paper p = { v, b.x, b.y, b.w / 300 };
    double e = pow(fmin(1, pow(10, -db / 20) / 0.6), 0.7), sin_a = fmax(fmin(1, us / 630), sin(6 * 3.14159265358979 / 180)), half = 132 * sin_a;
    double rows = fmax(1, 6 * pow(e, 2.7) * (0.6 + 0.4 * fmin(1, 700 / hz))), bow = 20 * pow(sin_a, 1.3), step = 15, front = 122 - fmax(0, 122 - 18 - step * (rows - 1) - bow - 9) / 2;   /* the last layer fades in */
    ink tone = on ? calm() : fg(0.5f), late = dark ? rgba(1, 0.62f, 0.04f, 1) : rgba(0.75f, 0.4f, 0, 1);
    bar(&p, 150, front + 19, 13, 13, fg(0.6f));
    for (int side = -1; side <= 1; side += 2) bar(&p, 150 + side * half, front, 20, 10, us > 630 && on ? late : fg(on ? 0.85f : 0.5f));   /* later than any head makes it */
    for (int r = 0; r < 6; r++) {
        double t = r / 5.0, seen = fmin(1, (rows - r - 0.3) / 0.7), wide = fmin(144, half * (1 + 0.15 * t)), y = front - 18 - step * r, q[25][2];
        if (seen <= 0) break;
        for (int i = 0; i < 25; i++) { double pan = i / 12.0 - 1; q[i][0] = 150 + pan * wide; q[i][1] = y - bow * (1 - pan * pan); }
        wire(&p, q, 25, 8, fade(tone, tone.a * (float)((1 - 0.65 * t) * seen)));
    }
}

/* The sound of one side, the resistor it has to go through, and what is left of it on the other side. */
void resistor_draw(view *v, box b, double below, bool on)
{
    static const double SOUND[] = { 0.5, 0.8, 0.6, 1, 0.7, 0.9, 0.6 };
    paper p = { v, b.x, b.y, b.w / 300 };
    double y = 65, left = pow(10, -below / 40), q[11][2] = { { 98, y }, { 112, y } };   /* half as tall at -12 dB; nothing but dots: silence */
    ink tone = on ? calm() : fg(0.5f), c = fg(on ? 0.85f : 0.5f);
    for (int i = 0; i < 7; i++) {
        bar(&p, 12 + i * 12, y, 7, 70 * SOUND[i], tone);
        bar(&p, 216 + i * 12, y, 7, fmax(7, 70 * SOUND[i] * left), fade(tone, tone.a * (float)(0.35 + 0.65 * left)));
    }
    for (int i = 0; i < 6; i++) { q[2 + i][0] = 118 + i * 11; q[2 + i][1] = y + (i % 2 ? 14 : -14); }
    q[8][0] = 179; q[8][1] = y; q[9][0] = 200; q[9][1] = y;
    wire(&p, q, 10, 5, c);
    wire(&p, (const double[][2]){ { 192, y - 8 }, { 200, y }, { 192, y + 8 } }, 3, 5, c);
    const wchar_t *const T[] = { L"One side", L"Resistor", below < 0.05 ? L"Other side 0 dB" : F(L"Other side \u2212%d dB", (int)lround(below)) };
    static const float X[] = { 48, 148, 246 };
    for (int i = 0; i < 3; i++) text(v, at(p.x + (X[i] - 54) * p.k, p.y + 106 * p.k, 108 * p.k, 18 * p.k), T[i], 13, REGULAR, CENTRE, fg(0.6f));
}

/* Arrows from both sides, and the sound where they meet: the more crossfeed, the more of it. */
void glyph_draw(view *v, float x, float y, float w, glyph kind, ink c)
{
    paper p = { v, x - w / 2, y - w * 14 / 44, w / 44 };
    float thick = fmaxf(2 * p.k, 1.4f);
#define BAR(x_, y_, w_, h_) round_box(v, at(p.x + (float)(x_) * p.k, p.y + (float)(y_) * p.k, (float)(w_) * p.k, (float)(h_) * p.k), 99, c)
#define LINE(...) do { const double q_[][2] = { __VA_ARGS__ }; D2D1_POINT_2F to_[N(q_)]; for (int i_ = 0; i_ < (int)N(q_); i_++) to_[i_] = on_it(&p, q_[i_][0], q_[i_][1]); stroke(v, to_, N(q_), thick, c); } while (0)
    switch (kind) {
    case G_OFF: ring(v, x, y, 9.5f * p.k + thick / 2, thick, c); LINE({ 15.3, 7.3 }, { 28.7, 20.7 }); break;
    case G_LOW: case G_MEDIUM: case G_STRONG: {
        int half = (int)kind - 1;
        for (int i = -half; i <= half; i++) { double tall = 10 + 6 * half - 5 * abs(i); BAR(20.5 + i * 5, 14 - tall / 2, 3, tall); }
        for (int side = -1; side <= 1; side += 2) {
            double tip = 22 + side * (half * 5 + 6), back = tip + side * 3.6;
            LINE({ 22 + side * 20, 14 }, { tip, 14 }); LINE({ back, 10.4 }, { tip, 14 }, { back, 17.6 });
        }
        break;
    }
    case G_CUSTOM: {
        static const double AT[][2] = { { 5, 28 }, { 14, 15 }, { 23, 24 } };
        for (int i = 0; i < 3; i++) { double h = AT[i][0], to = AT[i][1]; LINE({ 8, h }, { to - 5, h }); LINE({ to + 5, h }, { 36, h }); BAR(to - 2, h - 4, 4, 8); }
        break;
    }
    case G_AMOUNT: case G_CUTOFF: {
        static const double TALL[2][4] = { { 6, 11, 16, 22 }, { 22, 22, 14, 6 } };
        for (int i = 0; i < 4; i++) { double h = TALL[kind == G_CUTOFF][i]; BAR(9 + i * 7.5, 25 - h, 4, h); }
        break;
    }
    case G_DELAY: BAR(6, 3, 4, 22); BAR(34, 3, 4, 22); for (int i = 0; i < 3; i++) BAR(14.3 + i * 6, 12.3, 3.4, 3.4); break;   /* here at once, there later */
    case G_SOURCE: BAR(5, 3, 4, 22); BAR(12, 8, 4, 12); LINE({ 22, 14 }, { 39, 14 }); LINE({ 33, 8 }, { 39, 14 }, { 33, 20 }); break;
    case G_RESISTOR: LINE({ 4, 14 }, { 9, 14 }, { 12, 8.5 }, { 17, 19.5 }, { 22, 8.5 }, { 27, 19.5 }, { 32, 8.5 }, { 35, 14 }, { 40, 14 }); break;
    }
#undef BAR
#undef LINE
}
