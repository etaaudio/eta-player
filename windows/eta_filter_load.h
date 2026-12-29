/* The ETA Filter add-on, loaded by the players' own outputs: a library from ETA in the Add-ons folder, checked as the BAE add-on is (addon/addon_check.h).
 * Without it, or if it isn't from ETA, nothing of the filter runs and the sound is as without it: plain dither for lossy songs.
 * The processing itself is in the private add-on, not here. This header only calls it. Both players use it. SPDX-License-Identifier: MIT */
#ifndef ETA_FILTER_LOAD_H
#define ETA_FILTER_LOAD_H
#include "../addon/addon_check.h"
#include <stdbool.h>
#include <stddef.h>
#ifdef __APPLE__
#include <dlfcn.h>
#endif

#define ETA_FILTER_API 1
#ifdef _WIN32
#define ETA_FILTER_LIB "eta_filter.dll"
#else
#define ETA_FILTER_LIB "libeta_filter.dylib"
#endif

typedef struct {
    void *lib;
    unsigned (*api)(void);
    void *(*make)(double);
    void (*drop)(void *);
    void (*reset)(void *, double);
    void (*on)(void *, int);
    void (*frame)(void *, double[2]);
    int (*active)(const void *);
} eta_filter_lib;

/* One instance of the filter, in the converter. */
typedef struct {
    bool on;        /* the user, or a lossy song while Automatic */
    void *f;
} eta_filter;

static eta_filter_lib FILTER_LIB;   /* lib NULL: not loaded */

#if defined _WIN32 || defined __APPLE__
/* The folder of the add-ons, which updates of the player leave alone: ~/Library/Application Support/ETA/Add-ons/eta-filter, %LOCALAPPDATA%\ETA\Add-ons\eta-filter. */
static inline bool eta_filter_folder(char *out, size_t cap)
{
#ifdef _WIN32
    char base[3 * LONG_PATH];
    const wchar_t *w = _wgetenv(L"LOCALAPPDATA");
    return w && snprintf(out, cap, "%s\\ETA\\Add-ons\\eta-filter", utf8(w, base, sizeof base)) < (int)cap;
#else
    const char *home = getenv("HOME");
    return home && snprintf(out, cap, "%s/Library/Application Support/ETA/Add-ons/eta-filter", home) < (int)cap;
#endif
}

/* Loads it once, if it is there and from ETA. by NULL: ETA. NULL, or why it isn't loaded; then nothing of the filter is there. */
static inline const char *eta_filter_load(const char *folder, const addon_signer *by)
{
    static const char *const NAMES[] = { "eta_filter_api", "eta_filter_new", "eta_filter_free", "eta_filter_reset", "eta_filter_on", "eta_filter_frame", "eta_filter_active" };
    eta_filter_lib l = { 0 };
    void **const to[] = { (void **)&l.api, (void **)&l.make, (void **)&l.drop, (void **)&l.reset, (void **)&l.on, (void **)&l.frame, (void **)&l.active };
    char dir[3 * 1024], p[PATH];
    FILE *f = NULL;
    if (FILTER_LIB.lib) return NULL;
    if (!folder) { if (!eta_filter_folder(dir, sizeof dir)) return MISSING; folder = dir; }
    const char *bad = addon_check(folder, ETA_FILTER_LIB, by, &f);
    if (!bad) {
        in_folder(folder, ETA_FILTER_LIB, p);
#ifdef _WIN32
        wchar_t w[LONG_PATH];
        wide(p, w, LONG_PATH);
        for (wchar_t *c = w; *c; c++) if (*c == L'/') *c = L'\\';
        l.lib = LoadLibraryExW(w, NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
        for (size_t i = 0; l.lib && i < sizeof NAMES / sizeof *NAMES; i++) { FARPROC a = GetProcAddress(l.lib, NAMES[i]); memcpy(to[i], &a, sizeof a); }
#else
        /* ponytail: between the check and this a program of the same user could change the file; one that can do that can change this process too */
        l.lib = dlopen(p, RTLD_NOW | RTLD_LOCAL);
        for (size_t i = 0; l.lib && i < sizeof NAMES / sizeof *NAMES; i++) *to[i] = dlsym(l.lib, NAMES[i]);
#endif
        if (!l.lib) bad = "This add-on couldn't be started on this computer.";
        for (size_t i = 0; !bad && i < sizeof NAMES / sizeof *NAMES; i++) if (!*to[i]) bad = "This add-on needs another version of ETA Player.";
        if (!bad && l.api() != ETA_FILTER_API) bad = "This add-on needs another version of ETA Player.";
        if (!bad) FILTER_LIB = l;
#ifdef _WIN32
        else if (l.lib) FreeLibrary(l.lib);
#else
        else if (l.lib) dlclose(l.lib);
#endif
    }
    if (f) fclose(f);
    return bad;
}
/* For the window, whose second process loads it: whether it is there and from ETA. said: that process's answer, which is remembered, or -1: none, as nothing plays. */
static inline bool eta_filter_there(int said)
{
    static int there = -1;
    char dir[3 * 1024];
    FILE *f = NULL;
    if (said >= 0) there = said;
    else if (there < 0) { there = eta_filter_folder(dir, sizeof dir) && !addon_check(dir, ETA_FILTER_LIB, NULL, &f); if (f) fclose(f); }
    return there;
}
#endif
static inline bool eta_filter_installed(void) { return FILTER_LIB.lib != NULL; }

/* The user's switch. AUTO: never touched. Then lossy songs have it while Dither is Automatic, and others don't. */
enum { FILTER_AUTO, FILTER_ON, FILTER_OFF };
static const char *const FILTER_WORDS[] = { "auto", "on", "off" };
static inline bool filter_runs(int want, bool lossy, bool automatic) { return eta_filter_installed() && (want == FILTER_ON || (want == FILTER_AUTO && lossy && automatic)); }

/* A song starts. The repair of lossy songs, which will be a part of this same filter, comes in the add-on's eta_filter_frame (repair_lossy there): the players need no other call for it. */
static inline void filter_open(eta_filter *f, double rate)
{
    if (!f->f && eta_filter_installed()) f->f = FILTER_LIB.make(rate);
    if (f->f) { FILTER_LIB.reset(f->f, rate); FILTER_LIB.on(f->f, f->on); }
}
static inline void filter_frame(eta_filter *f, double rate, double s[2])
{
    if (!f->f && f->on) filter_open(f, rate);   /* switched on in the middle of a song */
    if (!f->f) return;
    FILTER_LIB.on(f->f, f->on);
    FILTER_LIB.frame(f->f, s);
}
static inline void filter_close(eta_filter *f) { if (f->f) FILTER_LIB.drop(f->f); f->f = NULL; }
static inline bool filter_active(const eta_filter *f) { return f->f && FILTER_LIB.active(f->f); }
#endif

