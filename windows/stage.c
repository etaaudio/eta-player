/* Where crossfeed puts the sound: BAE's drawing, from BAE Sender (app/BAEPlayer.swift, as mac/App/Crossfeed.swift has it); that copy leads.
 * SPDX-License-Identifier: MPL-2.0
 *
 * Delay sets the width (through a 630 us head), amount how far sound leaves the head, cutoff how deep the stage goes. b: 300 x 172, or the same shape in another size. */
#include "app.h"
#include <math.h>

typedef struct { double cx, half, bow; } room;
static double hw(const room *r, double t) { return fmin(146, r->half * 1.12 * (1 + 0.25 * t)); }
static double y_at(const room *r, double base, double pan, double t) { return base - r->bow * (1 + 0.4 * t) * (1 - pan * pan); }

void stage_draw(view *v, box b, bool mono, double db, double hz, double us, bool on)
{
    static const double DOTS[][2] = { { -0.95, 0.15 }, { -0.6, 0.55 }, { -0.3, 0.95 }, { 0, 0.3 }, { 0.05, 0.75 }, { 0.35, 1 }, { 0.65, 0.45 }, { 0.9, 0.1 },
        { -0.15, 0.05 }, { 0.5, 0.8 }, { -0.8, 0.85 }, { 0.2, 0.5 }, { -0.45, 0.25 }, { 0.8, 0.7 }, { -0.05, 0.55 } };
    const double RAD = 3.14159265358979 / 180, front = 146, deep = 88, sq = 18;
    double k = b.w / 300, e = pow(fmin(1, pow(10, -(mono ? 0 : db) / 20) / 0.6), 0.7), angle = asin(fmin(1, us / 630)) / RAD, dull = hz > 0 ? fmin(1, 700 / hz) : 1, sin_a = sin(fmax(angle, 6) * RAD);
    bool far_ = !mono && us > 630;
    double depth = mono ? deep : deep * e * (0.6 + 0.4 * dull), back = front - depth;
    room r = { 150, mono ? 16 : 132 * sin_a, mono ? 0 : e * 40 * pow(sin_a, 1.3) };
    ink blue = on ? dark ? rgba(0.25f, 0.6f, 1, 1) : rgba(0, 0.42f, 0.9f, 1) : fg(0.5f), orange = dark ? rgba(1, 0.62f, 0.04f, 1) : rgba(0.75f, 0.4f, 0, 1), line = far_ && on ? orange : blue, soft = fg(0.6f);
#define X(at_) (b.x + (float)((at_) * k))
#define Y(at_) (b.y + (float)((at_) * k))
    if (e > 0.02) {
        D2D1_POINT_2F p[50];
        for (int i = 0; i <= 24; i++) {
            double pan = -1 + i / 12.0;
            p[i] = (D2D1_POINT_2F){ X(r.cx + pan * hw(&r, 0)), Y(y_at(&r, front + 7, pan, 0)) };
            p[49 - i] = (D2D1_POINT_2F){ X(r.cx + pan * hw(&r, 1)), Y(y_at(&r, back, pan, 1)) };
        }
        float E = (float)e;
        shape(v, p, 50, Y(back - r.bow), Y(front), fade(blue, 0.06f * E), fade(blue, 0.28f * E), grey(1, 0.7f * E), fade(blue, 0.3f * E));
    }
    double sx = mono ? 0 : r.half * (0.3 + 0.7 * e), sp = sx / fmax(1, hw(&r, 0));
    wchar_t deg[20];
    swprintf(deg, N(deg), L"%d\u00b0", (int)lround(angle));
    for (int side = -1; side <= 1; side += 2) {
        double x = r.cx + side * sx, y = y_at(&r, front, sp, 0) + (1 - e) * 14;
        box s = at(X(x - sq / 2), Y(y - sq / 2), (float)(sq * k), (float)(sq * k));
        round_box(v, s, (float)(6 * k), fade(line, 0.25f));
        round_line(v, s, (float)(6 * k), 1.2f, mix(line, grey(1, 1), 0.4f));
        if (side > 0 && !mono) { if (x > 265) text(v, at(X(x) - 30, s.y + s.h + 1, 60, 14), deg, 11, REGULAR, CENTRE, soft); else text(v, at(s.x + s.w + 5, s.y, 40, s.h), deg, 11, REGULAR, LEFT, soft); }
    }
    for (int i = 0; i < (int)N(DOTS); i++) {
        double p = DOTS[i][0] * 0.92, d = DOTS[i][1];
        double xo = r.cx + p * hw(&r, d), yo = y_at(&r, front - 2 - d * (depth - 8), p, d), xi = r.cx + DOTS[i][0] * 20, yi = front + 16 - d * 6;
        double rr = (3 + i % 3) * (0.6 + 0.4 * e), x = xi + (xo - xi) * e, y = yi + (yo - yi) * e;
        circle(v, X(x), Y(y), (float)(rr * k), fade(blue, 0.5f + (float)(i % 4) * 0.12f));
        circle(v, X(x - rr * 0.3), Y(y - rr * 0.35), (float)(rr * k * 0.45), grey(1, 0.5f));
    }
#undef X
#undef Y
    const wchar_t *says = !on ? L"off" : e < 0.05 ? L"inside your head" : mono ? L"one source, full depth" : e < 0.6 ? L"opening up" : L"wide and deep";
    float half = b.w / 2;
    text(v, at(b.x, b.y, half, 16), L"Width", 11, REGULAR, LEFT, soft);
    text(v, at(b.x, b.y + 15, half, 20), e < 0.05 ? L"Between your ears" : mono ? L"Centre" : F(L"\u00b1%ls", deg), 14, SEMIBOLD, LEFT, far_ && on ? orange : fg(on ? 1 : 0.6f));
    text(v, at(b.x + half, b.y, half, 16), L"Stage", 11, REGULAR, RIGHT, soft);
    text(v, at(b.x + half, b.y + 15, half, 20), says, 14, SEMIBOLD, RIGHT, fg(on ? 1 : 0.6f));
}
