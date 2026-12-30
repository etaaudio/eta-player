/* The library's folders, read on a thread of their own: a NAS can hang in any file. SPDX-License-Identifier: MIT
 *
 * That thread alone has the index (`keep`); the window gets a finished shelf each time (WM_APP_SHELF). What was found before shows at once; the folders are
 * looked through 15 s later, quietly. Windows gives every file's date with its name, so a look reads only files that are new or changed. */
#include "app.h"
#include <shlwapi.h>

typedef struct { char *path; double changed; } file;
typedef struct { file *f; int n, cap; char **unread; int nunread; map beside; } files;   /* unread: folders that couldn't be listed: what was known of them stays; beside: for cover_look, of each folder that was */

static double seconds_of(FILETIME t) { return (double)(((ULONGLONG)t.dwHighDateTime << 32 | t.dwLowDateTime) / 10000) / 1000; }   /* whole ms, as library.txt keeps it: else every start reads all songs again */
double changed_at(const char *path)
{
    wchar_t w[LONG_PATH];
    WIN32_FILE_ATTRIBUTE_DATA d;
    return GetFileAttributesExW(wide(path, w, N(w)), GetFileExInfoStandard, &d) ? seconds_of(d.ftLastWriteTime) : 0;
}

typedef struct { wchar_t name[MAX_PATH]; bool dir; double changed; } entry;
static int by_name(const void *a, const void *b) { return StrCmpLogicalW(((const entry *)a)->name, ((const entry *)b)->name); }

static void put_file(files *o, const char *path, double changed)
{
    if (o->n == o->cap) {
        file *f = realloc(o->f, (size_t)(o->cap ? 2 * o->cap : 256) * sizeof *f);
        if (!f) return;
        o->f = f; o->cap = o->cap ? 2 * o->cap : 256;
    }
    if ((o->f[o->n].path = _strdup(path))) o->f[o->n++].changed = changed;
}
static void files_free(files *o) { for (int i = 0; i < o->n; i++) free(o->f[i].path); for (int i = 0; i < o->nunread; i++) free(o->unread[i]); free(o->f); free(o->unread); map_free(&o->beside); memset(o, 0, sizeof *o); }

/* A folder's music, in Explorer's order. Hidden folders, @eaDir (a Synology's own copies) and links are left out: a link could lead round in a circle. */
static void list_folder(files *o, const wchar_t *dir, int deep, volatile LONG *stop)
{
    wchar_t p[LONG_PATH];
    char u[3 * LONG_PATH];
    entry *e = NULL;
    int n = 0, cap = 0;
    if (deep > 40 || (stop && *stop) || swprintf(p, N(p), L"%ls\\*", dir) < 0) return;
    WIN32_FIND_DATAW d;
    uint64_t beside = NO_COVER_FILES;
    HANDLE h = FindFirstFileExW(p, FindExInfoBasic, &d, FindExSearchNameMatch, NULL, FIND_FIRST_EX_LARGE_FETCH);
    DWORD err = 0;
    if (h != INVALID_HANDLE_VALUE) {
        do {
            bool sub = d.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY;
            for (int i = 0; i < 5; i++) if (!_wcsicmp(d.cFileName, COVER_FILES[i])) beside += (uint64_t)d.ftLastWriteTime.dwHighDateTime << 32 | d.ftLastWriteTime.dwLowDateTime;
            if (d.cFileName[0] == '.' || !wcscmp(d.cFileName, L"@eaDir") || (d.dwFileAttributes & FILE_ATTRIBUTE_HIDDEN) || (sub && (d.dwFileAttributes & FILE_ATTRIBUTE_REPARSE_POINT) && d.dwReserved0 != IO_REPARSE_TAG_CLOUD)) continue;
            if (!sub && !is_music(utf8(d.cFileName, u, sizeof u))) continue;
            if (n == cap) { entry *t = realloc(e, (size_t)(cap ? 2 * cap : 64) * sizeof *t); if (!t) break; e = t; cap = cap ? 2 * cap : 64; }
            wcscpy(e[n].name, d.cFileName); e[n].dir = sub; e[n++].changed = seconds_of(d.ftLastWriteTime);
        } while (FindNextFileW(h, &d));
        err = GetLastError();
        FindClose(h);
    } else err = GetLastError();
    if (err != ERROR_NO_MORE_FILES && err != ERROR_FILE_NOT_FOUND) {   /* a NAS that is off, or went off meanwhile */
        char **t = realloc(o->unread, (size_t)(o->nunread + 1) * sizeof *t);
        if (t) { o->unread = t; if ((t[o->nunread] = _strdup(utf8(dir, u, sizeof u)))) o->nunread++; }
    }
    else { void **v = map_at(&o->beside, utf8(dir, u, sizeof u), true); if (v) *v = (void *)(uintptr_t)beside; }
    if (n) qsort(e, (size_t)n, sizeof *e, by_name);
    for (int i = 0; i < n; i++) {
        if (swprintf(p, N(p), L"%ls\\%ls", dir, e[i].name) < 0) continue;   /* longer than anything of ours takes */
        if (e[i].dir) list_folder(o, p, deep + 1, stop); else put_file(o, utf8(p, u, sizeof u), e[i].changed);
    }
    free(e);
}

enum { UNREADABLE = -1 };   /* a rate: Windows was asked and doesn't know either. 0 in the library is from before it was asked */
song *read_song(const char *path, double changed)
{
    wchar_t w[LONG_PATH];
    char ext[12];
    tags t;
    memset(&t, 0, sizeof t);
    ext_of(path, ext, sizeof ext);
    FILE *f = _wfopen(wide(path, w, N(w)), L"rb");
    if (f) { eta_tags_read(f, ext, false, &t); fclose(f); }
    if (f && !t.f.kind[0] && is_mf(path)) for (int i = 0; ext[i] && i < 7; i++) t.f.kind[i] = (char)toupper((unsigned char)ext[i]);   /* AAC, WMA: only Windows can read those */
    if (f && t.f.rate <= 0 && is_mf(path) && !ask_windows(path, &t) && GetFileAttributesW(w) != INVALID_FILE_ATTRIBUTES) t.f.rate = UNREADABLE;
    eta_tags_from_name(path, &t);
    song *s = song_new(path, f ? changed : -1, &t, false);   /* -1: read it again next time */
    eta_tags_free(&t);
    return s;
}

/* ---- files for the playlist ---- */

void added_free(added *a) { for (int i = 0; i < a->n; i++) song_drop(a->s[i]); for (int i = 0; i < a->ndirs; i++) free(a->dirs[i]); free(a->s); free(a->dirs); free(a); }

typedef struct { char **p; int n, dropped; } paths;
static DWORD WINAPI add_thread(void *arg)
{
    paths *j = arg;
    added *a = calloc(1, sizeof *a);
    files all = { 0 };
    wchar_t w[LONG_PATH];
    if (!a || !(a->dirs = calloc((size_t)j->n + 1, sizeof(char *)))) abort();
    a->dropped = j->dropped;
    for (int i = 0; i < j->n; i++) {
        DWORD at = GetFileAttributesW(wide(j->p[i], w, N(w)));
        if (at == INVALID_FILE_ATTRIBUTES) { free(j->p[i]); continue; }
        if (at & FILE_ATTRIBUTE_DIRECTORY) { a->folders = true; list_folder(&all, w, 0, NULL); a->dirs[a->ndirs++] = j->p[i]; continue; }
        if (is_music(j->p[i])) { a->files = true; put_file(&all, j->p[i], changed_at(j->p[i])); }
        free(j->p[i]);
    }
    if (!(a->s = calloc((size_t)all.n + 1, sizeof *a->s))) abort();
    for (int i = 0; i < all.n; i++) a->s[a->n++] = read_song(all.f[i].path, all.f[i].changed);
    files_free(&all);
    free(j->p); free(j);
    if (!PostMessageW(win, WM_APP_ADDED, 0, (LPARAM)a)) added_free(a);
    return 0;
}
void add_paths(char **p, int n, int dropped)
{
    paths *j = malloc(sizeof *j);
    if (!j) abort();
    *j = (paths){ p, n, dropped };
    HANDLE t = CreateThread(NULL, 0, add_thread, j, 0, NULL);
    if (t) CloseHandle(t);
}

static DWORD WINAPI list_thread(void *arg)
{
    added *all = arg, *a = NULL;
    ULONGLONG since = GetTickCount64();
    for (int i = 0; i < all->n; i++) {
        if (!a) { a = calloc(1, sizeof *a); if (!a || !(a->s = calloc((size_t)(all->n - i), sizeof *a->s))) abort(); a->from = i; }
        a->s[a->n++] = read_song(all->s[i]->path, changed_at(all->s[i]->path));
        if (i + 1 < all->n && GetTickCount64() - since < 400) continue;
        PostMessageW(win, WM_APP_READ, i + 1 == all->n, (LPARAM)a);
        a = NULL;
        since = GetTickCount64();
    }
    added_free(all);
    return 0;
}
void read_list(song *const *s, int n)
{
    added *a = calloc(1, sizeof *a);
    if (!a || !(a->s = calloc((size_t)n + 1, sizeof *a->s))) abort();
    for (int i = 0; i < n; i++) a->s[a->n++] = song_ref(s[i]);
    HANDLE t = CreateThread(NULL, 0, list_thread, a, 0, NULL);
    if (t) CloseHandle(t); else added_free(a);
}

/* ---- the library ---- */

typedef struct order_ { struct order_ *next; int what; char *folder; } job;   /* what: 'a'dd, 'r'emove, another 'c'over, 'u'ndone, 'e'ditions, or LOOK_... */
static job *jobs;
static CRITICAL_SECTION mu;
static HANDLE wake;
static volatile LONG as_one;   /* all editions of an album */
static volatile LONG stop;   /* something else is wanted: leave off, the next look goes on */
static keep K;
static int said_missing;   /* how many of `gone` the window knows of */
static map again;     /* songs to read once more whatever their date says: something wrote into them. The value: NULL once that is done */
static char **gone;   /* folders that couldn't be listed in the last look */
static int ngone;
static char near_ids[2][NEAR_MOST][2300];
static int nnear[2];
static bool unsaved;
static bool anew;     /* everything is to be read again: until a look got through the files and the covers. ponytail: after another order it starts over; a mark at each song if that ever takes too long */
static HANDLE rests;   /* set while nothing is looked for: all is saved */

void news_free(news *n) { if (!n) return; shelf_free(n->s); for (int i = 0; i < n->nfolders; i++) free(n->folders[i]); for (int i = 0; i < n->nmissing; i++) free(n->missing[i]); free(n->folders); free(n->missing); free(n); }

static bool is_gone(const song *s, void *arg) { (void)arg; for (int i = 0; i < ngone; i++) if (path_inside(s->path, gone[i])) return true; return false; }
static void publish(void)
{
    news *n = calloc(1, sizeof *n);
    if (!n || !(n->folders = calloc((size_t)K.nfolders + 1, sizeof(char *)))) abort();
    for (int i = 0; i < K.nfolders; i++) n->folders[n->nfolders++] = _strdup(K.folders[i]);
    n->s = shelf_make(&K, as_one, is_gone, NULL);
    if (ngone && !(n->missing = calloc((size_t)ngone, sizeof(char *)))) abort();
    for (int i = 0; i < ngone; i++) n->missing[n->nmissing++] = _strdup(gone[i]);
    said_missing = ngone;
    if (!PostMessageW(win, WM_APP_SHELF, 0, (LPARAM)n)) news_free(n);
}
static void doing(const wchar_t *t) { wchar_t *w = _wcsdup(t); if (w && !PostMessageW(win, WM_APP_DOING, 0, (LPARAM)w)) free(w); }

/* The same for the suggestions add-on, which reads the Mac's format. It may have the file open: then the next save does it, or the next start, as this one is older than library.txt. */
static void save_json(void)
{
    wchar_t p[LONG_PATH], q[LONG_PATH];
    FILE *f = _wfopen(app_file(L"library.json.new", q), L"wb");
    if (!f) return;
    bool ok = keep_json(&K, f);
    app_file(L"library.json", p);
    if (fclose(f) || !ok) return;
    for (int i = 0; i < 20 && !MoveFileExW(q, p, MOVEFILE_REPLACE_EXISTING); i++) Sleep(50);
}
static bool json_old(void)
{
    WIN32_FILE_ATTRIBUTE_DATA a, b;
    wchar_t w[LONG_PATH];
    return GetFileAttributesExW(app_file(L"library.txt", w), GetFileExInfoStandard, &a) && (!GetFileAttributesExW(app_file(L"library.json", w), GetFileExInfoStandard, &b) || CompareFileTime(&b.ftLastWriteTime, &a.ftLastWriteTime) < 0);
}

static void save(void)
{
    wchar_t p[LONG_PATH], q[LONG_PATH];
    FILE *f = _wfopen(app_file(L"library.new", q), L"wb");
    if (!f) return;
    bool ok = keep_save(&K, f);
    if (!fclose(f) && ok && MoveFileExW(q, app_file(L"library.txt", p), MOVEFILE_REPLACE_EXISTING)) { unsaved = false; save_json(); }
}

typedef struct { map found; files *f; } here;
static bool stays(const song *s, void *arg)   /* there, or in a folder that can't be listed now, or in one that isn't in the library: it may come back */
{
    here *h = arg;
    if (map_at(&h->found, s->path, false)) return true;
    for (int i = 0; i < h->f->nunread; i++) if (path_inside(s->path, h->f->unread[i])) return true;
    for (int i = 0; i < K.nfolders; i++) if (path_inside(s->path, K.folders[i])) return false;
    return true;
}

/* Songs are heard side by side, a batch at a time: as many as should take five seconds, going by the batch before. What was heard then goes into the library together. */
enum { EARS_MOST = 8, BATCH_MOST = 512, BATCH_MS = 5000 };
static struct { const song *g; int at, key; double bpm; bool done; } ear[BATCH_MOST + 3];   /* at: what the progress says; + 3: an album stays together */
static int nears, batch = EARS_MOST;
static volatile LONG next_ear;

static DWORD WINAPI listener(void *arg)
{
    (void)arg;
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    SetThreadPriority(GetCurrentThread(), THREAD_MODE_BACKGROUND_BEGIN);   /* the music comes first */
    wchar_t w[LONG_PATH];
    for (LONG i; !stop && (i = InterlockedIncrement(&next_ear) - 1) < nears;) {
        listen_to(ear[i].g->path, ear[i].g->seconds, &ear[i].bpm, &ear[i].key);
        ear[i].done = GetFileAttributesW(wide(ear[i].g->path, w, N(w))) != INVALID_FILE_ATTRIBUTES;   /* its folder went away meanwhile: next time */
    }
    CoUninitialize();
    return 0;
}

static void hear(const song *g, int at) { ear[nears].g = g; ear[nears].at = at; ear[nears++].done = false; }
static void hear_batch(const wchar_t *what, int of)   /* what `hear` was given */
{
    wchar_t t[120];
    SYSTEM_INFO si;
    HANDLE h[EARS_MOST];
    int n = 0;
    ULONGLONG from = GetTickCount64();
    GetSystemInfo(&si);
    int most = (int)si.dwNumberOfProcessors - 1;
    most = most < 1 ? 1 : most > EARS_MOST ? EARS_MOST : most;
    next_ear = 0;
    while (n < most && n < nears && (h[n] = CreateThread(NULL, 0, listener, NULL, 0, NULL))) n++;
    if (!n) listener(NULL);
    do { LONG i = next_ear; swprintf(t, N(t), L"%ls, %d of %d", what, ear[i < 1 ? 0 : i > nears ? nears - 1 : i - 1].at, of); doing(t); } while (n && WaitForMultipleObjects((DWORD)n, h, TRUE, 500) == WAIT_TIMEOUT);
    for (int i = 0; i < n; i++) CloseHandle(h[i]);
    for (int i = 0; i < nears; i++) if (ear[i].done) { keep_put(&K, song_heard(ear[i].g, ear[i].bpm, ear[i].key)); unsaved = true; }
    ULONGLONG took = GetTickCount64() - from;
    double fit = (double)nears * BATCH_MS / (double)(took ? took : 1);
    if (!stop) batch = fit < EARS_MOST ? EARS_MOST : fit > BATCH_MOST ? BATCH_MOST : (int)fit;
    nears = 0;
}

void library_near(int which, const char *const *ids, int n)
{
    EnterCriticalSection(&mu);
    nnear[which] = n = n < NEAR_MOST ? n : NEAR_MOST;
    for (int i = 0; i < n; i++) snprintf(near_ids[which][i], sizeof near_ids[which][i], "%s", ids[i]);
    LeaveCriticalSection(&mu);
}

static const song *unheard(const album *a, int i)   /* song i of the three that speak for an album, if its key isn't known yet */
{
    void **v = i < a->n ? map_at(&K.songs, a->songs[i]->path, false) : NULL;
    return v && ((song *)*v)->key == UNHEARD ? *v : NULL;
}
static bool quiet(void) { return !playing || paused; }
/* The keys take the longest, so they come last: first the albums on screen, and while music plays only those in the queue. */
static void listen_for_keys(const shelf *s)
{
    wchar_t w[LONG_PATH];
    char *todo = calloc((size_t)s->n + 1, 1);
    int left = 0, many, at_ = 0;
    bool some = false, said = false;
    ULONGLONG shown = GetTickCount64(), saved = shown;
    if (!todo) return;
    for (int i = 0; i < s->n; i++) if (unheard(&s->a[i], 0) || unheard(&s->a[i], 1) || unheard(&s->a[i], 2)) todo[i] = 1, left++;
    for (many = left; left && !stop;) {
        if (unsaved && GetTickCount64() - saved > 30000) { save(); saved = GetTickCount64(); }   /* not in every turn: the disk may be full */
        int i = -1, which = quiet() ? ON_SCREEN : IN_QUEUE;
        EnterCriticalSection(&mu);
        for (int k = 0; k < nnear[which] && i < 0; k++) { int f = shelf_find(s, near_ids[which][k]); if (f >= 0 && todo[f]) i = f; }
        LeaveCriticalSection(&mu);
        if (i < 0 && which == ON_SCREEN) { while (!todo[at_]) at_++; i = at_; }
        if (i < 0 && !nears) {   /* music plays, and its keys are known */
            if (some) { publish(); some = false; }
            if (said) { doing(L""); said = false; }
            Sleep(500);
            continue;
        }
        if (i >= 0) {
            todo[i] = 0; left--;
            for (int j = 0; j < 3; j++) {
                const song *g = unheard(&s->a[i], j);
                if (g && GetFileAttributesW(wide(g->path, w, N(w))) != INVALID_FILE_ATTRIBUTES) hear(g, many - left);   /* else its folder is away: next time */
            }
            if (left && nears < EARS_MOST) continue;   /* few, so that what comes on screen has its turn soon */
        }
        if (nears) { hear_batch(L"Finding musical keys", many); said = some = true; }
        if (some && GetTickCount64() - shown > 5000) { publish(); shown = GetTickCount64(); some = false; }
    }
    nears = 0;
    if (some) publish();
    if (unsaved) save();
    free(todo);
}

static uint64_t beside(files *all, const char *song)   /* for cover_look; 0: its folder wasn't read */
{
    char dir[3 * LONG_PATH];
    snprintf(dir, sizeof dir, "%s", song);
    char *cut = strrchr(dir, '\\');
    if (cut) *cut = 0;
    void **v = map_at(&all->beside, dir, false);
    uint64_t of = v ? (uint64_t)(uintptr_t)*v : 0;
    return of && of != NO_COVER_FILES && cover_alone(song) ? of + 1 : of;   /* + 1: whether albums share the folder decides which cover goes first, so a sample from before that changed is made anew, and so is one from 2.6.0 or older, which went by the other rule */
}
static void share(const shelf *parts) { map m = { 0 }; shelf_shared(parts, &m); covers_shared(m); }

static void look_through(int what)
{
    files all = { 0 };
    wchar_t w[LONG_PATH], t[120];
    char id[2300];
    map fresh = { 0 };   /* albums with something new: their cover may be another too */
    ULONGLONG shown = GetTickCount64(), saved = shown;
    bool some = false;
    int read = 0;
    if (what) doing(L"Looking for music\u2026");
    for (int i = 0; i < K.nfolders && !stop; i++) list_folder(&all, wide(K.folders[i], w, N(w)), 0, &stop);
    for (int i = 0; i < ngone; i++) free(gone[i]);
    free(gone);
    gone = calloc((size_t)all.nunread + 1, sizeof *gone);
    for (ngone = 0; gone && ngone < all.nunread; ngone++) if (!(gone[ngone] = _strdup(all.unread[ngone]))) break;
    for (int i = 0; i < all.n && !stop; i++) {
        void **v = map_at(&K.songs, all.f[i].path, false);
        const song *had = v && ((song *)*v)->changed == all.f[i].changed && !anew ? *v : NULL;
        void **once = map_at(&again, all.f[i].path, false);
        bool more = once && *once;
        bool ask = had && !had->f.rate && is_mf(had->path);
        if (had && !song_lacks(had) && !more && !ask) continue;
        song *s = read_song(all.f[i].path, all.f[i].changed);
        if (more && s->changed >= 0) {
            *once = NULL;
            cover_gone(s->path, s->changed);
            if (had && (had->heard || s->bpm)) { song *t = song_heard(s, had->bpm, had->key); song_drop(s); s = t; }   /* it sounds as before */
            had = NULL;
        }
        if (had && s->changed < 0) { song_drop(s); continue; }   /* it can't be read now: next time */
        if (had && ask) {   /* with its length known it is also heard anew: from its first quarter on, not from its start */
            if (s->f.rate <= 0 && (had->heard || s->bpm)) { song *t = song_heard(s, had->bpm, had->key); song_drop(s); s = t; }
            had = NULL;
        }
        if (had) { song *t = song_filled(had, s->year, s->day, s->kbps); song_drop(s); keep_put(&K, t); }   /* known, but from before there were days and original dates, or bitrates */
        else { keep_put(&K, s); album_id(s, id, sizeof id); *map_at(&fresh, id, true) = s->path; }
        some = unsaved = true;
        read++;
        ULONGLONG now = GetTickCount64();
        if (now - shown > 1000) { swprintf(t, N(t), L"Reading music, %d songs", read); doing(t); publish(); shown = GetTickCount64(); }
        if (now - saved > 30000) { save(); saved = now; }
    }
    if (!stop) {
        here h = { { 0 }, &all };
        size_t had = K.songs.n;
        for (int i = 0; i < all.n; i++) map_at(&h.found, all.f[i].path, true);
        keep_filter(&K, stays, &h);
        map_free(&h.found);
        if (K.songs.n != had) some = unsaved = true;
    }
    if (some || ngone || said_missing) publish();

    shelf *s = shelf_parts(&K);
    share(s);
    int failed = 0;   /* samples, one after the other: the disk is full, so don't read every cover for nothing */
    for (int i = 0; i < s->n && !stop; i++) {   /* the covers' colours */
        uint8_t px[24 * 24 * 4];
        eta_seen e;
        const char *first = s->a[i].songs[0]->path;
        double date = s->a[i].songs[0]->changed;
        uint64_t by = beside(&all, first);
        void **l = map_at(&K.looks, s->a[i].id, false);
        if (l && *l && (failed > 2 || sample_there(first, date, by)) && !map_at(&fresh, s->a[i].id, false) && !(what && !((sight *)*l)->l.known) && !(((sight *)*l)->l.known && !((sight *)*l)->has)) continue;   /* known, but from before there were small ones: once more */
        if (GetFileAttributesW(wide(first, w, N(w))) == INVALID_FILE_ATTRIBUTES) continue;   /* its folder is away */
        bool is = cover_look(first, date, by, px), kept = sample_there(first, date, by);
        failed = kept ? 0 : failed + 1;
        if (!is && !kept && l && *l) continue;   /* its folder went away just now */
        if (is) eta_look(px, 2, &e);
        keep_look(&K, s->a[i].id, is ? (look){ e.hue, e.light, true } : (look){ -1, 0, false }, is ? e.small : NULL);
        unsaved = some = true;
        if (GetTickCount64() - shown > 1500) { swprintf(t, N(t), L"Finding cover colors, %d of %d", i + 1, s->n); doing(t); publish(); shown = GetTickCount64(); }
    }
    if (!stop) anew = false;
    if (some) publish();
    if (unsaved) save();
    some = false;
    shelf *row = shelf_make(&K, as_one, is_gone, NULL);   /* as the window has it: albums put together may begin with another song */
    for (int i = 0; i < row->n && !stop && failed < 3; i++) {   /* their samples */
        uint8_t px[24 * 24 * 4];
        const album *g = &row->a[i];
        uint64_t by = beside(&all, g->face);
        if (g->dated < 0 || sample_there(g->face, g->dated, by) || GetFileAttributesW(wide(g->face, w, N(w))) == INVALID_FILE_ATTRIBUTES) continue;
        cover_look(g->face, g->dated, by, px);
        failed = sample_there(g->face, g->dated, by) ? 0 : failed + 1;
        if (GetTickCount64() - shown > 1500) { swprintf(t, N(t), L"Looking at covers, %d of %d", i + 1, row->n); doing(t); shown = GetTickCount64(); }
    }
    shelf_free(row);
    if (!stop) samples_tidy(s);
    /* ponytail: three songs speak for an album without tempo tags; all of them if that ever sorts badly. */
    for (int i = 0; i <= s->n && !stop; i++) {
        for (int j = 0; i < s->n && !s->a[i].bpm && j < s->a[i].n && j < 3; j++) {
            const song *g = s->a[i].songs[j];
            if (!g->heard && GetFileAttributesW(wide(g->path, w, N(w))) != INVALID_FILE_ATTRIBUTES) hear(g, i + 1);
        }
        if (!nears || (i < s->n && nears < batch)) continue;
        hear_batch(L"Finding tempos", s->n);
        some = true;
        if (GetTickCount64() - shown > BATCH_MS / 2) { publish(); shown = GetTickCount64(); some = false; }
        if (unsaved && GetTickCount64() - saved > 30000) { save(); saved = GetTickCount64(); }
    }
    nears = 0;   /* stopped before they were heard */
    if (some) publish();
    if (unsaved) save();
    listen_for_keys(s);
    shelf_free(s); files_free(&all); map_free(&fresh);
    doing(L"");
}

static DWORD WINAPI library(void *arg)
{
    (void)arg;
    wchar_t p[LONG_PATH], q[LONG_PATH];
    CoInitializeEx(NULL, COINIT_MULTITHREADED);
    FILE *f = _wfopen(app_file(L"library.txt", p), L"rb");
    if (f) {
        bool ok = keep_load(&K, f);
        fclose(f);
        if (!ok) CopyFileW(p, app_file(L"library.damaged.txt", q), FALSE);   /* what could be read of it is there; the folders have the rest */
    }
    shelf *s = shelf_parts(&K);
    share(s);
    shelf_free(s);
    publish();
    if (json_old()) save_json();
    SetThreadPriority(GetCurrentThread(), THREAD_MODE_BACKGROUND_BEGIN);   /* the music comes first, also at the disk */
    bool due = K.nfolders > 0;
    if (due && !K.songs.n) library_look(LOOK_CHANGED);   /* it was closed before anything was read: at once, and it says so */
    for (;;) {
        SetEvent(rests);
        bool told = WaitForSingleObject(wake, due ? 15000 : INFINITE) == WAIT_OBJECT_0;
        ResetEvent(rests);
        int what = 0;
        EnterCriticalSection(&mu);
        job *j = jobs;
        jobs = NULL;
        InterlockedExchange(&stop, 0);
        LeaveCriticalSection(&mu);
        if (told && !j) continue;
        told = j;   /* also when the order came just as the time was over */
        bool look = due || !told;
        while (j) {
            job *n = j->next;
            look |= j->what != 'e';
            if (j->what == 'a') { unsaved |= keep_add(&K, j->folder); if (what < LOOK_CHANGED) what = LOOK_CHANGED; }
            else if (j->what == 'r') { keep_remove(&K, j->folder); unsaved = true; }
            else if (j->what == 'c' || j->what == 'u') {   /* the dates needn't tell: its picture may be a file beside the songs, and a drive's clock may be coarse */
                char id[2300];
                for (size_t i = 0; i < K.songs.cap; i++) if (K.songs.k[i] && (j->what == 'c' ? in_album_folder : path_inside)(K.songs.k[i], j->folder)) { *map_at(&again, K.songs.k[i], true) = &again; album_id(K.songs.v[i], id, sizeof id); keep_unlook(&K, id); unsaved = true; }
            } else if (j->what != 'e' && j->what > what) what = j->what;
            free(j->folder); free(j);
            j = n;
        }
        if (told) { publish(); if (unsaved) save(); }   /* the player may be closed before anything is read */
        if (!look) continue;   /* no file is different */
        anew |= what == LOOK_EVERYTHING;
        look_through(what);
        due = stop;
    }
    return 0;
}

static void post(int what, const char *folder)
{
    job *j = calloc(1, sizeof *j), **p;
    if (!j) return;
    j->what = what;
    j->folder = folder ? _strdup(folder) : NULL;
    EnterCriticalSection(&mu);
    for (p = &jobs; *p; p = &(*p)->next) {}
    *p = j;
    InterlockedExchange(&stop, 1);
    LeaveCriticalSection(&mu);
    SetEvent(wake);
}
void library_add(const char *folder) { post('a', folder); }
void library_remove(const char *folder) { post('r', folder); }
void library_cover(const char *folder) { post('c', folder); }
void library_undone(const char *folder) { post('u', folder); }
void library_look(int what) { post(what, NULL); }
void library_editions(bool one) { InterlockedExchange(&as_one, one); post('e', NULL); }

void library_start(bool one)
{
    as_one = one;
    InitializeCriticalSection(&mu);
    wake = CreateEventW(NULL, FALSE, FALSE, NULL);
    rests = CreateEventW(NULL, TRUE, FALSE, NULL);
    HANDLE t = CreateThread(NULL, 0, library, NULL, 0, NULL);
    if (t) CloseHandle(t);
}
void library_end(void) { InterlockedExchange(&stop, 1); WaitForSingleObject(rests, 3000); }   /* what was found since the last save goes in */
