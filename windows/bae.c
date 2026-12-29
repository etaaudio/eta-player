/* The BAE add-on in the window: getting it, and what is set for each of this PC's outputs. panel.c draws it; the process that plays (output.c) loads and runs it.
 * SPDX-License-Identifier: MIT */
#include "app.h"
#include "../bae/addon.h"
#include "../bae/tone.h"
#include "../bae/controls.h"

/* From a thread to the window: WM_APP_BAE */
typedef enum { LOOKED, GOT, HEARD, PRESET, LINK } kind;
typedef struct {
    kind kind;
    tone_is is;                 /* LOOKED */
    bool ok;
    wchar_t of[200];            /* the output it was asked for */
    wchar_t text[2048];         /* what is wrong, or the link */
    bae_settings s;             /* PRESET */
    char *cmd;                  /* what to ask, while it is on its way */
} news_;
static tone_is is = TONE_UNKNOWN;
static wchar_t told[300];
static bool bad;

static void say_so(const wchar_t *t, bool wrong) { lstrcpynW(told, t, N(told)); bad = wrong; }
static void post(news_ *n) { if (!PostMessageW(win, WM_APP_BAE, 0, (LPARAM)n)) free(n); }
static bool on_thread(LPTHREAD_START_ROUTINE f, news_ *n)
{
    HANDLE t = n ? CreateThread(NULL, 0, f, n, 0, NULL) : NULL;
    if (t) CloseHandle(t); else free(n);
    return t;
}

/* ---- the add-on itself ---- */

static wchar_t *beside(const wchar_t *name, wchar_t *out)   /* a file or folder in Add-ons. out: LONG_PATH */
{
    wchar_t w[100];
    CreateDirectoryW(app_file(L"Add-ons", out), NULL);
    swprintf(w, N(w), L"Add-ons\\%ls", name);
    return app_file(w, out);
}
static char *folder(const wchar_t *name, char *out) { wchar_t w[LONG_PATH]; return utf8(beside(name, w), out, 3 * LONG_PATH); }
static DWORD WINAPI look_now(void *arg)   /* its signature takes a moment: not on the window's thread */
{
    news_ *n = arg;
    char f[3 * LONG_PATH], v[40] = "";
    wchar_t w[LONG_PATH];
    n->is = addon_bad(folder(L"bae", f), NULL) ? TONE_NONE : TONE_OLD;
    FILE *in = n->is == TONE_OLD ? _wfopen(beside(L"bae\\version", w), L"rb") : NULL;
    if (in) { v[fread(v, 1, sizeof v - 1, in)] = 0; fclose(in); }
    v[strcspn(v, "\r\n")] = 0;
    if (!strcmp(v, BAE_ADDON_VERSION)) n->is = TONE_THERE;
    post(n);
    return 0;
}
static void look_again(void) { news_ *n = calloc(1, sizeof *n); if (n) n->kind = LOOKED; is = TONE_LOOKING; if (!on_thread(look_now, n)) is = TONE_NONE; }
tone_is tone_there(void) { if (is == TONE_UNKNOWN) look_again(); return is; }
const wchar_t *tone_told(bool *wrong) { *wrong = bad; return told; }

static DWORD WINAPI get(void *arg)
{
    static const char *const FILES[] = { "SHA256SUMS", "SHA256SUMS.sig", BAE_ADDON_LIB };
    news_ *n = arg;
    char to[3 * LONG_PATH], in[3 * LONG_PATH];
    wchar_t path[300], name[60], w[LONG_PATH];
    uint8_t sum[32];
    addon_drop(folder(L"bae.new", to));   /* what is left of one that was cut off */
    CreateDirectoryW(beside(L"bae.new", w), NULL);
    for (int i = 0; i < (int)N(FILES) && !n->text[0]; i++) {
        const wchar_t *why = L"";
        swprintf(path, N(path), L"/" BAE_ADDON_REPO "/releases/download/" BAE_ADDON_TAG BAE_ADDON_VERSION "/%hs", FILES[i]);
        swprintf(name, N(name), L"bae.new\\%hs", FILES[i]);
        HANDLE f = CreateFileW(beside(name, w), GENERIC_WRITE, 0, NULL, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, NULL);
        if (f == INVALID_HANDLE_VALUE) { wcscpy(n->text, L"Couldn't save the file on this PC."); break; }
        int code = web_get(L"github.com", path, NULL, BAE_ADDON_MOST, f, sum, NULL, &why);
        CloseHandle(f);
        if (code == 404) wcscpy(n->text, L"BAE can't be downloaded yet. Try again later.");
        else if (code == 403 || code == 429) wcscpy(n->text, L"GitHub got too many requests from your internet connection. Try again later.");
        else if (code && code != 200) swprintf(n->text, N(n->text), L"GitHub sent an error (%d). Try again later.", code);
        else if (!code) lstrcpynW(n->text, why, N(n->text));
    }
    if (!n->text[0]) {
        FILE *f = _wfopen(beside(L"bae.new\\version", w), L"wb");
        bool ok = f && fputs(BAE_ADDON_VERSION "\n", f) >= 0;
        if (f && fclose(f)) ok = false;
        const char *e = ok ? addon_install(to, folder(L"bae", in), NULL) : "Couldn't save the file on this PC.";
        if (e) wide(e, n->text, N(n->text));
    }
    if (n->text[0]) addon_drop(to);
    post(n);
    return 0;
}
void tone_download(void)
{
    if (is == TONE_GETTING || is == TONE_LOOKING) return;
    news_ *n = calloc(1, sizeof *n);
    if (n) n->kind = GOT;
    say_so(L"", false);
    if (on_thread(get, n)) is = TONE_GETTING;
}

/* ---- what is set, for each output ---- */

/* Read anew each time: the threads that talk to the player ask too. */
static const wchar_t *key(const wchar_t *what, wchar_t k[240]) { swprintf(k, 240, L"%ls %ls", what, out_id); return k; }
static int nibble(wchar_t c) { return c >= '0' && c <= '9' ? c - '0' : c >= 'a' && c <= 'f' ? c - 'a' + 10 : -1; }
static bool from_hex(const wchar_t *h, bae_settings *s)
{
    uint8_t *b = (uint8_t *)s;
    for (size_t i = 0; i < 2 * sizeof *s; i++) {
        int v = nibble(h[i]);   /* also where it ends too early */
        if (v < 0) return false;
        b[i / 2] = (uint8_t)(i % 2 ? b[i / 2] | v : v << 4);
    }
    if (h[2 * sizeof *s]) return false;
    const bae_control *c;
    for (int i = 0; (c = bae_control_at(i)); i++) if (!isfinite(bae_get(s, c))) return false;
    bae_own(s);
    return true;
}
static void to_hex(const bae_settings *s, wchar_t h[2 * sizeof(bae_settings) + 1])
{
    for (size_t i = 0; i < sizeof *s; i++) swprintf(h + 2 * i, 3, L"%02x", ((const uint8_t *)s)[i]);
}
bae_settings tone_get(void)
{
    wchar_t k[240], h[2 * sizeof(bae_settings) + 2];
    bae_settings s;
    setting_words(key(L"bae", k), h, N(h));
    return from_hex(h, &s) ? s : bae_first();
}
void tone_put(const bae_settings *s)
{
    wchar_t k[240], h[2 * sizeof(bae_settings) + 1];
    to_hex(s, h);
    set_setting_words(key(L"bae", k), h);
}
static bool wanted(void) { wchar_t k[240]; return setting(L"convert", 1) && setting(key(L"bae on", k), 0); }   /* as crossfeed, it needs Convert When Needed */
bool tone_on(void) { return out_here && wanted(); }
void tone_switch(bool on)
{
    wchar_t k[240];
    set_setting(key(L"bae on", k), on);
    say_so(L"", false);
    tone_send();
}

/* Convolution's file: a copy, as the one that was chosen may go. Each output has its own, with a new name every time: the player reads a file again only when its path is another. */
static bool response_file(wchar_t *path)   /* LONG_PATH */
{
    wchar_t k[240], f[80];
    setting_words(key(L"bae file", k), f, N(f));
    if (wcsncmp(f, L"bae-response-", 13) || wcspbrk(f, L"\\/:\t")) return false;   /* only ours: it is also what gets deleted */
    return GetFileAttributesW(beside(f, path)) != INVALID_FILE_ATTRIBUTES;
}
const wchar_t *tone_response(void)
{
    static wchar_t name[260];
    wchar_t k[240], path[LONG_PATH];
    if (!response_file(path)) return L"";
    setting_words(key(L"bae file name", k), name, N(name));
    return name[0] ? name : L"Impulse response";
}
void tone_set_response(const char *from)   /* NULL: none */
{
    wchar_t k[240], was[LONG_PATH], w[LONG_PATH], part[LONG_PATH], to[LONG_PATH], f[80] = L"";
    WIN32_FILE_ATTRIBUTE_DATA a;
    bool had = response_file(was);
    say_so(L"", false);
    if (from) {
        FILETIME t;
        wide(from, w, N(w));
        if (!GetFileAttributesExW(w, GetFileExInfoStandard, &a)) { say_so(L"The impulse response can't be read.", true); return; }
        if (a.nFileSizeHigh || a.nFileSizeLow > BAE_IR_MAX_BYTES) { say_so(L"The impulse response is larger than 16 MB.", true); return; }
        GetSystemTimePreciseAsFileTime(&t);
        swprintf(f, N(f), L"bae-response-%08lx%08lx.wav", t.dwHighDateTime, t.dwLowDateTime);
        beside(f, to);
        if (swprintf(part, N(part), L"%ls.part", to) < 0 || !CopyFileW(w, part, FALSE) || !SetFileAttributesW(part, FILE_ATTRIBUTE_NORMAL) || !MoveFileExW(part, to, MOVEFILE_WRITE_THROUGH)) {
            DeleteFileW(part);
            say_so(L"Couldn't save the impulse response on this PC.", true);
            return;
        }
        const wchar_t *name = wcsrchr(w, '\\');
        set_setting_words(key(L"bae file name", k), name ? name + 1 : w);
    } else set_setting_words(key(L"bae file name", k), NULL);
    set_setting_words(key(L"bae file", k), from ? f : NULL);
    if (had) DeleteFileW(was);
}

/* ---- the player ---- */

/* A slider moves faster than a build is made: one command waits at most, and says what is set when it is its turn. */
static volatile LONG waits;
static DWORD WINAPI send_it(void *arg)
{
    char r[8192];
    (void)arg;
    if (!ask_within(10000, "play bae", r, sizeof r) && out_here && !jbool(r, "ok")) tone_heard(r);
    InterlockedExchange(&waits, 0);   /* also if it never came to its turn */
    return 0;
}
void tone_send(void)
{
    if (InterlockedExchange(&waits, 1)) return;
    HANDLE t = CreateThread(NULL, 0, send_it, NULL, 0, NULL);
    if (t) CloseHandle(t); else InterlockedExchange(&waits, 0);
}
char *tone_words(void)   /* to free */
{
    size_t cap = 6 * LONG_PATH + 2 * sizeof(bae_settings) + 40;
    char *c = malloc(cap), f[3 * LONG_PATH], r[3 * LONG_PATH] = "";
    wchar_t h[2 * sizeof(bae_settings) + 1], w[LONG_PATH];
    InterlockedExchange(&waits, 0);
    if (!c) return NULL;
    if (!wanted()) return strcpy(c, "play bae off");
    bae_settings s = tone_get();
    to_hex(&s, h);
    if (response_file(w)) utf8(w, r, sizeof r);
    snprintf(c, cap, "play bae on\t%s\t%ls\t%s", folder(L"bae", f), h, r);
    return c;
}
void tone_heard(const char *j)
{
    news_ *n = calloc(1, sizeof *n);
    if (!n) return;
    n->kind = HEARD;
    n->ok = jbool(j, "ok");
    wcscpy(n->of, out_id);
    if (!jstr(j, n->ok ? "no_response" : "error", n->text, 300)[0] && !n->ok) wcscpy(n->text, L"BAE couldn't be turned on.");
    post(n);
}
static DWORD WINAPI ask_it(void *arg)
{
    news_ *n = arg;
    char r[8192];
    const char *key_ = n->kind == LINK ? "link" : "settings", *p;
    size_t len;
    if (ask_within(10000, n->cmd, r, sizeof r)) r[0] = 0;
    free(n->cmd); n->cmd = NULL;
    n->ok = jbool(r, "ok") && (p = jfind(r, key_)) && *p == '"' && (len = strcspn(p + 1, "\"")) < N(n->text);
    if (n->ok) for (size_t i = 0; i <= len; i++) n->text[i] = i < len ? (unsigned char)p[1 + i] : 0;   /* only ASCII */
    if (n->ok && n->kind == PRESET) n->ok = from_hex(n->text, &n->s);
    if (!n->ok && !jstr(r, "error", n->text, 300)[0]) wcscpy(n->text, n->kind == LINK ? L"The link couldn't be made." : L"The preset couldn't be read.");
    post(n);
    return 0;
}
static void ask_for(kind k, const char *with)
{
    news_ *n = calloc(1, sizeof *n);
    char f[3 * LONG_PATH];
    size_t cap = 3 * LONG_PATH + strlen(with) + 40;
    if (!n || !(n->cmd = malloc(cap))) { free(n); return; }
    n->kind = k;
    wcscpy(n->of, out_id);
    snprintf(n->cmd, cap, "play bae %s\t%s\t%s", k == LINK ? "link" : "preset", folder(L"bae", f), with);
    char *cmd = n->cmd;
    say_so(L"", false);
    if (!on_thread(ask_it, n)) free(cmd);
}
void tone_copy(void)
{
    wchar_t h[2 * sizeof(bae_settings) + 1];
    char u[sizeof h];
    bae_settings s = tone_get();
    to_hex(&s, h);
    ask_for(LINK, utf8(h, u, sizeof u));
}
void tone_paste(void)
{
    char u[2048] = "";
    if (OpenClipboard(win)) {
        HANDLE h = GetClipboardData(CF_UNICODETEXT);
        const wchar_t *w = h ? GlobalLock(h) : NULL;
        if (w) {
            w += wcsspn(w, L" \t\r\n");
            size_t n = wcscspn(w, L" \t\r\n"), i = 0;
            for (; i < n && n < sizeof u && w[i] < 128; i++) u[i] = (char)w[i];
            u[i == n ? n : 0] = 0;   /* a link is all ASCII */
            GlobalUnlock(h);
        }
        CloseClipboard();
    }
    if (u[0]) ask_for(PRESET, u); else say_so(L"Copy a BAE preset link first.", true);
}
static bool to_clipboard(const wchar_t *t)
{
    size_t n = (wcslen(t) + 1) * sizeof *t;
    HGLOBAL g = GlobalAlloc(GMEM_MOVEABLE, n);
    void *p = g ? GlobalLock(g) : NULL;
    if (p) { memcpy(p, t, n); GlobalUnlock(g); }
    bool ok = p && OpenClipboard(win);
    if (ok) { ok = EmptyClipboard() && SetClipboardData(CF_UNICODETEXT, g); CloseClipboard(); }
    if (!ok && g) GlobalFree(g);
    return ok;
}

/* WM_APP_BAE, on the window's thread */
void tone_news(LPARAM lp)
{
    news_ *n = (news_ *)lp;
    bool here = out_here && !wcscmp(n->of, out_id);   /* else another output was chosen meanwhile */
    switch (n->kind) {
    case LOOKED: is = n->is; break;
    case GOT: if (n->text[0]) say_so(n->text, true); look_again(); break;
    case HEARD:
        if (!here) break;
        if (!n->ok) { wchar_t k[240]; set_setting(key(L"bae on", k), 0); if (is != TONE_GETTING) look_again(); }   /* its folder may have gone */
        if (n->text[0] || bad) say_so(n->text, n->text[0]);
        break;
    case PRESET:
        if (!here) break;
        if (n->ok) { bae_settings s = tone_get(); bae_take(&s, &n->s); tone_put(&s); if (tone_on()) tone_send(); }
        say_so(n->ok ? L"Preset pasted" : n->text, !n->ok);
        break;
    case LINK:
        if (!here) break;
        if (n->ok) { bool ok = to_clipboard(n->text); say_so(ok ? L"Link copied" : L"Another program is using the clipboard. Try again.", !ok); } else say_so(n->text, true);
        break;
    }
    free(n);
}
