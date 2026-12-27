/* Tidy Up Library: a window that lets ETA Meta look through a music folder, shows what it found, and does what the user ticks. ETA Meta is a program of its own
 * (engine.c). It is started by the Start button and by nothing else, and ends when it's done. SPDX-License-Identifier: MIT */
#include "app.h"
#include "engine.h"
#include "../mac/App/cd.h"      /* the disc and the icons are the Mac's own */
#include "../mac/App/steps.h"
#include <wincodec.h>
#include <dwmapi.h>

enum { WM_ANSWER = WM_APP + 100 };
enum { T_START = ID_TIDY, T_SWITCH, T_TICK, T_ALL, T_DO, T_SKIP, T_UNDO, T_FOLDER, T_SCROLL, T_KEY, T_KEY_WEB, T_KEY_FIELD, T_KEY_SAVE, T_KEY_REMOVE, T_KEY_BACK };
enum { UNPACK, DOUBLES, MERGE, FIX, SORT, COVERS, STEPS };
static const struct { const wchar_t *name, *about, *key; } STEP[STEPS] = {
    { L"Unpack", L"Takes music out of .zip files", L"tidyUnpack" }, { L"Duplicates", L"Moves extra copies of MP3s to another folder", L"tidyDoubles" },
    { L"Merge", L"Puts albums split over several folders together", L"tidyMerge" }, { L"Fix tags", L"Asks MusicBrainz for missing names and numbers", L"tidyFix" },
    { L"Sort", L"Puts songs in folders: Artist / Album / Song", L"tidySort" }, { L"Covers", L"Asks Discogs and MusicBrainz for missing covers", L"tidyCovers" } };
typedef struct { int number, songs, under; bool on, doubt; double bytes; wchar_t head[300], sub[600]; uint8_t *pic; size_t size; ID2D1Bitmap *bmp; unsigned target; } item;   /* under: this row says more about row `under` - 1, and has no tick */
typedef struct { char **f; int n; uint8_t *body; size_t size; } answer;
typedef enum { IDLE, LOOKING, REVIEW, DOING } state;

HWND tidy_win;
static view T;
static engine *eng;
static state is;
static int step = -1, wait_for;   /* wait_for: orders without an end yet */
static bool opened, stopping, moved_any;
static bool on[STEPS];
static bool keep_note;
static wchar_t archive_at[60];
static wchar_t result[STEPS][100], head[200], count[200], note[300], folder[LONG_PATH];
static item *items;
static int nitems, part, done_n, closed;              /* part: sort has three lists, one after the other */
static const char *const LIST[] = { "sort", "pictures", "leftovers" };
static float scrolled;
static double turned, turning_since;

/* The page for the Discogs key. The key is only ever in its field, and on its way to ETA Meta, which keeps it. */
static enum { K_ASKING, K_NONE, K_KEPT, K_GOOD, K_REFUSED, K_UNSURE, K_FAILED } key_is;
static enum { K_LOOK, K_TRY, K_REMOVE } key_did;
static bool key_page, key_there;
static HWND key_edit;
static WNDPROC key_was;

static float all_high;   /* the list as a whole */
static void again(void) { if (tidy_win) InvalidateRect(tidy_win, NULL, FALSE); }
static bool turns(void) { return is == LOOKING || is == DOING; }
static void enter(state s)
{
    bool was = turns();
    is = s;
    if (turns() && !was) { turning_since = now_s(); SetTimer(tidy_win, 1, still ? 250 : 16, NULL); }
    if (!turns() && was) { turned = fmod(turned + (now_s() - turning_since) * 150, 360); KillTimer(tidy_win, 1); }
    again();
}

/* ---- the engine ---- */

static wchar_t *engine_exe(void)
{
    static wchar_t p[LONG_PATH];
    DWORD n = GetModuleFileNameW(NULL, p, LONG_PATH - 20);
    wchar_t *e = n ? wcsrchr(p, '\\') : NULL;
    if (e) wcscpy(e + 1, L"eta-meta.exe");
    return p;
}
HBITMAP tidy_mark(int side)   /* logo/cd-mark-light-small.svg, 168 wide: Windows' menus are light */
{
    BITMAPINFO b = { .bmiHeader = { sizeof b.bmiHeader, side, -side, 1, 32, BI_RGB } };
    uint8_t *px = NULL;
    HBITMAP m = CreateDIBSection(NULL, &b, DIB_RGB_COLORS, (void **)&px, NULL, 0);
    for (int i = 0; m && i < side * side; i++) {
        float one = 168.0f / (float)side, x = ((float)(i % side) + 0.5f) * one - 84, y = 84 - ((float)(i / side) + 0.5f) * one, r = hypotf(x, y), a = atan2f(y, x);
        float to = a > 0.314f && a < 1.257f ? fabsf(r - 48) : fminf(hypotf(x - 45.65f, y - 14.83f), hypotf(x - 14.83f, y - 45.65f));
        float line = fminf(fabsf(r - 76), fabsf(r - 20)), k = fmaxf(0, fminf(1, (5.5f - line) / one + 0.5f)), g = fmaxf(0, fminf(1, (6 - to) / one + 0.5f));
        px[4 * i] = (uint8_t)(110 * k + 63 * g * (1 - k)); px[4 * i + 1] = (uint8_t)(42 * k + 162 * g * (1 - k)); px[4 * i + 2] = (uint8_t)(46 * k + 201 * g * (1 - k));
        px[4 * i + 3] = (uint8_t)(255 * (k + g * (1 - k)));
    }
    return m;
}
bool tidy_there(void) { return GetFileAttributesW(engine_exe()) != INVALID_FILE_ATTRIBUTES; }
static void hears(void *with, char **f, int n, const uint8_t *body, size_t size)   /* on the engine's thread */
{
    answer *a = calloc(1, sizeof *a);
    (void)with;
    if (!a) return;
    if ((a->f = calloc((size_t)n + 1, sizeof *a->f))) for (; a->n < n; a->n++) a->f[a->n] = _strdup(f[a->n]);
    if (size && (a->body = malloc(size))) { memcpy(a->body, body, size); a->size = size; }
    if (!PostMessageW(tidy_win, WM_ANSWER, 0, (LPARAM)a)) { for (int i = 0; i < a->n; i++) free(a->f[i]); free(a->f); free(a->body); free(a); }
}
static void answer_free(answer *a) { for (int i = 0; i < a->n; i++) free(a->f[i]); free(a->f); free(a->body); free(a); }
#define ORDER(...) do { if (engine_send(eng, __VA_ARGS__, NULL)) wait_for++; } while (0)
static void items_free(void)
{
    for (int i = 0; i < nitems; i++) { free(items[i].pic); if (items[i].bmp) ID2D1Bitmap_Release(items[i].bmp); }
    free(items);
    items = NULL; nitems = 0; scrolled = 0;
}
static item *item_of(int number, bool make)
{
    for (int i = nitems - 1; i >= 0; i--) if (items[i].number == number) return &items[i];
    if (!make) return NULL;
    if (nitems % 64 == 0) { item *p = realloc(items, (size_t)(nitems + 64) * sizeof *p); if (!p) return NULL; items = p; }
    items[nitems] = (item){ .number = number, .on = true };
    return &items[nitems++];
}
static void engine_stop(void)
{
    engine *e = eng;
    eng = NULL;
    engine_end(e);
    MSG m;
    while (PeekMessageW(&m, tidy_win, WM_ANSWER, WM_ANSWER, PM_REMOVE)) answer_free((answer *)m.lParam);
    wait_for = 0;
}
static void finish(const wchar_t *title, const wchar_t *more)
{
    engine_stop();
    if (key_page) key_is = K_FAILED;
    opened = stopping = false; step = -1;
    items_free();
    wcscpy(head, title); lstrcpynW(count, more, N(count));
    enter(IDLE);
    if (moved_any) library_look(LOOK_CHANGED);   /* the library has to know where its songs are now */
    moved_any = false;
}
static void next_step(bool skip)
{
    char f[LONG_PATH * 3];
    items_free();
    if (step == SORT && part < 2 && !skip) part++;
    else { part = done_n = 0; while (++step < STEPS && !on[step]) wcscpy(result[step], L"Skipped"); }
    if (step == STEPS) { finish(L"Finished", L"Nothing changes until you press Start"); return; }
    wcscpy(head, STEP[step].name); wcscpy(count, L"Reading the folder");
    if (!keep_note) note[0] = 0;
    keep_note = false;
    archive_at[0] = 0; closed = 0;
    wait_for = 0;
    if (!opened) ORDER("open", utf8(folder, f, sizeof f));
    if (step == UNPACK) ORDER("archives"); else if (step == FIX) ORDER("tags"); else if (step == DOUBLES) ORDER("dupes"); else if (step == MERGE) ORDER("merges"); else if (step == SORT) ORDER(LIST[part]); else { ORDER("covers"); ORDER("search", "discogs"); ORDER("search", "musicbrainz"); }
    enter(LOOKING);
}
static void key_order(int did, const char *k)   /* one order, then the engine ends again */
{
    if (eng) return;
    key_did = did; key_is = K_ASKING;
    if (!(eng = engine_start(engine_exe(), hears, NULL))) key_is = K_FAILED;
    else if (did == K_LOOK) ORDER("key", "discogs"); else ORDER(did == K_TRY ? "try" : "key", "discogs", k);
    again();
}
static void key_ended(bool ok, const char *why)
{
    engine_stop();
    if (!ok && !strcmp(why, "key-refused")) key_is = K_REFUSED;
    else if (key_did == K_REMOVE) { if (ok) key_there = false; key_is = ok ? K_NONE : K_FAILED; }
    else if (!ok && !strcmp(why, "no-key")) { key_there = false; key_is = K_NONE; }
    else if (ok || !strcmp(why, "busy")) { key_there = true; key_is = !ok ? K_UNSURE : key_did == K_TRY ? K_GOOD : K_KEPT; }
    else key_is = K_FAILED;
    again();
}
static void key_save(void)
{
    wchar_t w[300] = L"";
    char k[900];
    if (eng || !key_edit) return;
    GetWindowTextW(key_edit, w, N(w));
    wchar_t *from = w + wcsspn(w, L" \t\r\n");
    for (size_t n = wcslen(from); n && wcschr(L" \t\r\n", from[n - 1]); ) from[--n] = 0;
    if (*from) { SetWindowTextW(key_edit, L""); key_order(K_TRY, utf8(from, k, sizeof k)); }
    SecureZeroMemory(w, sizeof w); SecureZeroMemory(k, sizeof k);
}
static void key_close(void)
{
    if (!key_page) return;
    if (eng) engine_stop();
    key_page = false;
    HWND e = key_edit;
    key_edit = NULL;
    if (e) { SetWindowTextW(e, L""); DestroyWindow(e); }
    if (tidy_win) SetFocus(tidy_win);
    again();
}
static LRESULT CALLBACK key_proc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    if (msg == WM_KEYDOWN && wp == VK_ESCAPE) { key_close(); return 0; }
    if (msg == WM_KEYDOWN && wp == VK_RETURN) { key_save(); return 0; }
    if (msg == WM_KEYDOWN && wp == VK_TAB) { T.focus_id = T_KEY_FIELD; T.focus_arg = 0; SetFocus(tidy_win); return SendMessageW(tidy_win, msg, wp, lp); }
    if (msg == WM_CHAR && (wp == VK_RETURN || wp == VK_ESCAPE || wp == VK_TAB)) return 0;   /* no beep */
    return CallWindowProcW(key_was, h, msg, wp, lp);
}
static void key_open(void)
{
    if (key_page || is != IDLE) return;
    if (!(key_edit = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | ES_AUTOHSCROLL | ES_PASSWORD, 0, 0, 10, 10, tidy_win, NULL, GetModuleHandleW(NULL), NULL))) return;
    key_was = (WNDPROC)SetWindowLongPtrW(key_edit, GWLP_WNDPROC, (LONG_PTR)key_proc);
    SendMessageW(key_edit, EM_SETLIMITTEXT, 250, 0);
    key_page = true; key_there = false;
    key_order(K_LOOK, NULL);
    SetFocus(key_edit);
}
static void start(void)
{
    if (eng) return;
    bool any = false;
    for (int i = 0; i < STEPS; i++) { any |= on[i]; result[i][0] = 0; }
    note[0] = 0;
    if (!folder[0]) { wcscpy(head, L"First, choose a folder"); again(); return; }
    if (!any) { wcscpy(head, L"First, switch on a step"); again(); return; }
    if (!(eng = engine_start(engine_exe(), hears, NULL))) { wcscpy(head, L"ETA Meta didn't start"); again(); return; }
    step = -1; opened = stopping = moved_any = false;
    next_step(false);
}
static void do_it(void)
{
    char *l = malloc((size_t)nitems * 8 + 1), n[16];
    size_t k = 0;
    int ticked = 0, rows = 0;
    if (!l) return;
    for (int i = 0; i < nitems; i++) rows += !items[i].under;
    wait_for = 0;
    note[0] = 0;
    for (int i = 0; i < nitems; i++) if (items[i].on && !items[i].under && (step != COVERS || items[i].pic)) {
        ticked++;
        if (step == COVERS) { snprintf(n, sizeof n, "%d", items[i].number); ORDER("save", n); }
        else k += (size_t)sprintf(l + k, "%s%d", k ? "," : "", items[i].number);
    }
    if (ticked) {
        if (step == UNPACK) ORDER("unpack", l);
        else if (step == FIX) ORDER("write", l);
        else if (step != COVERS) ORDER("move", step == DOUBLES ? "dupes" : step == MERGE ? "merges" : LIST[part], ticked == rows ? "all" : l);
        wcscpy(count, step == COVERS ? L"Saving" : step == UNPACK ? L"Unpacking" : step == FIX ? L"Writing" : L"Moving");
        if (wait_for) enter(DOING); else { wcscpy(note, L"The list is too long. Select fewer items."); again(); }
    }
    free(l);
}
static const wchar_t *reason(const char *r)
{
    static const struct { const char *r; const wchar_t *t; } R[] = { { "busy", L"Some songs or albums couldn't be looked up. MusicBrainz is busy, or there is no internet. Try again later." }, { "no-key", L"To search Discogs too, add your own key with the Discogs Key button." },
        { "key-refused", L"Discogs doesn't accept your key." }, { "no-folder", L"Can't find the folder." }, { "unread", L"Nothing was moved, because some of the folder can't be read." } };
    for (size_t i = 0; i < N(R); i++) if (!strcmp(R[i].r, r)) return R[i].t;
    return F(L"It didn't work (%ls).", W(r));
}
static void ended(char **f, int n)   /* an order did */
{
    bool ok = !strcmp(f[0], "done");
    const char *o = n > 1 ? f[1] : "", *why = n > 2 ? f[2] : "";
    if (key_page) { key_ended(ok, why); return; }
    if (wait_for > 0) wait_for--;
    if (!strcmp(o, "open")) opened = ok;
    if (!strcmp(o, "move") && ok) { opened = false; moved_any = true; }
    if (!strcmp(o, "unpack") || (!strcmp(o, "write") && ok)) opened = false;
    if (!ok && strcmp(why, "not-all") && strcmp(why, "stopped") && strcmp(why, "not-open") && !(note[0] && !strcmp(why, "not-moved"))) lstrcpynW(note, reason(why), N(note));
    if (wait_for) return;
    if (stopping) {
        const wchar_t *more = is == DOING && step != COVERS && step != UNPACK && !ok ? L"All moved files are back in their place" : is == DOING ? L"Earlier changes stay" : L"Nothing was changed in this step";
        wcscpy(result[step], L"Stopped");
        finish(L"Stopped", more);
        return;
    }
    if (!strcmp(o, "undo")) { moved_any = ok; finish(ok ? L"Undone" : L"Couldn't undo", ok ? count : L""); return; }
    if (is == DOING) {
        if (!ok && step != COVERS && step != UNPACK) { enter(REVIEW); return; }   /* all is back; the note says why */
        next_step(false);
        return;
    }
    if (!opened) { finish(L"It didn't work", note); return; }
    int m = 0;
    for (int i = 0; i < nitems; i++) if (step != COVERS || items[i].pic) items[m++] = items[i];   /* covers: those that were found */
    nitems = m;
    if (!m && closed) { swprintf(result[step], N(result[step]), L"%d can't be opened", closed); next_step(false); return; }
    if (!m) { if (!done_n) wcscpy(result[step], note[0] ? L"Not everything was checked" : L"Nothing to do"); next_step(false); return; }
    count[0] = 0;
    enter(REVIEW);
}
static const wchar_t *R(const char *path)   /* without the music folder in front, which is the same for all */
{
    const wchar_t *w = W(path);
    size_t n = 0;
    while (folder[n] && (towlower(folder[n]) == towlower(w[n]) || (folder[n] == '\\' && w[n] == '/'))) n++;
    return n && !folder[n] && w[n] == '/' ? w + n + 1 : n && !folder[n] && w[n - 1] == '/' ? w + n : w;
}
static void hear(answer *a)
{
    char **f = a->f;
    int n = a->n;
    if (!eng) return;
    if (!n) { finish(L"ETA Meta stopped", L"There was a problem. Press Start to try again"); return; }
    if (!strcmp(f[0], "eta-meta")) { if (n < 2 || strcmp(f[1], "1")) finish(L"Please update ETA", L"ETA Player and ETA Meta are from different versions"); }
    else if (!strcmp(f[0], "at") && n > 3) swprintf(count, N(count), L"%ls%ls of %ls %ls", archive_at, W(f[2]), W(f[3]), !strcmp(f[1], "archives") ? L"archives" : !strcmp(f[1], "files") ? L"files" : !strcmp(f[1], "folders") ? L"folders checked" : !strcmp(f[1], "written") ? L"songs written" : !strcmp(f[1], "songs") ? L"songs read" : !strcmp(f[1], "moved") ? L"files moved" : L"MP3s compared");
    else if (!strcmp(f[0], "looks") && n > 3) swprintf(count, N(count), L"%ls of %ls albums", W(f[2]), W(f[3]));
    else if (!strcmp(f[0], "twice") && n > 5) {
        item *i = item_of(atoi(f[1]), true);
        if (i) { i->songs = atoi(f[2]); i->bytes = atof(f[3]); lstrcpynW(i->head, R(f[4]), N(i->head)); swprintf(i->sub, N(i->sub), L"%d song%ls, %.1f MB. Stays in %.400ls", i->songs, i->songs == 1 ? L"" : L"s", i->bytes / 1e6, R(f[5])); }
    } else if (!strcmp(f[0], "merge") && n > 6) {
        item *i = item_of(atoi(f[1]), true);
        if (i) {
            i->songs = atoi(f[2]); i->doubt = f[3][0]; i->on = !i->doubt;   /* two editions, perhaps: the user has to tick it */
            swprintf(i->head, N(i->head), L"%.140ls, %.140ls", W(f[5]), W(f[4]));
            swprintf(i->sub, N(i->sub), L"%ls%d file%ls to %.400ls", i->doubt ? strstr(f[3], "years") ? L"Check this one: the years differ. " : L"Check this one: the folder names differ. " : L"", i->songs, i->songs == 1 ? L"" : L"s", R(f[6]));
        }
    } else if (!strcmp(f[0], "archive") && n > 7) {
        bool can = !strcmp(f[2], "can"), over = !strcmp(f[2], "left-over");
        int k = atoi(f[3]), there = atoi(f[4]);
        closed += !strcmp(f[2], "closed");
        item *i = can || over ? item_of(atoi(f[1]), true) : NULL;
        if (i) {
            i->songs = 1;
            lstrcpynW(i->head, R(f[7]), N(i->head));
            if (over) wcscpy(i->sub, L"You already have all its songs. Only the .zip file moves");
            else swprintf(i->sub, N(i->sub), L"%ls%.1f MB%ls%ls", k ? F(L"%d song%ls, ", k, k == 1 ? L"" : L"s") : L"", atof(f[6]) / 1e6, there ? F(L", %d songs are already there", there) : L"", atoi(f[5]) ? L", with .zip files inside" : L"");
        }
    } else if (!strcmp(f[0], "unpacking") && n > 2) { swprintf(archive_at, N(archive_at), L"Archive %ls of %ls: ", W(f[1]), W(f[2]));
    } else if (!strcmp(f[0], "unpacked") && n > 1) { moved_any = true; swprintf(result[step], N(result[step]), L"%d unpacked", ++done_n);
    } else if (!strcmp(f[0], "not-unpacked") && n > 3) { keep_note = true; lstrcpynW(note, W(f[3]), N(note)); if (!done_n) wcscpy(result[step], L"Not unpacked");
    } else if (!strcmp(f[0], "fix") && n > 7) {
        item *i = item_of(atoi(f[1]), true);
        if (i) {
            i->songs = atoi(f[2]); i->doubt = f[4][0]; i->on = !i->doubt;
            swprintf(i->head, N(i->head), L"%.140ls, %.140ls", W(f[6]), W(f[5]));
            swprintf(i->sub, N(i->sub), L"%ls%d of %ls songs, in %.400ls", i->doubt ? L"Check this one: not every song matches. " : L"", i->songs, W(f[3]), R(f[7]));
        }
    } else if (!strcmp(f[0], "tag") && n > 7) {
        item *of = item_of(atoi(f[1]), false);
        int under = of ? (int)(of - items) + 1 : 0;
        item *i = under ? item_of(-1 - nitems, true) : NULL;
        const char *cut = strrchr(f[2], '/');
        if (i) {
            i->under = under; i->on = false;
            lstrcpynW(i->head, W(cut ? cut + 1 : f[2]), N(i->head));
            size_t k = 0;
            for (int j = 3; j < 6; j++) if (f[j][0]) k += (size_t)swprintf(i->sub + k, N(i->sub) - k, L"%ls%ls \u201c%.150ls\u201d", k ? L", " : L"", j == 3 ? L"title" : j == 4 ? L"artist" : L"album", W(f[j]));
            for (int j = 6; j < 8; j++) if (atoi(f[j])) k += (size_t)swprintf(i->sub + k, N(i->sub) - k, L"%ls%ls %d", k ? L", " : L"", j == 6 ? L"number" : L"year", atoi(f[j]));
        }
    } else if (!strcmp(f[0], "wrote") && n > 1) { moved_any = true; swprintf(result[step], N(result[step]), L"%d written", done_n += atoi(f[1]));
    } else if (!strcmp(f[0], "untagged") && n > 2) { const char *cut = strrchr(f[1], '/'); keep_note = true; swprintf(note, N(note), L"%.100ls was not changed: %.150ls", W(cut ? cut + 1 : f[1]), W(f[2]));
    } else if (!strcmp(f[0], "place") && n > 5) {
        item *i = item_of(atoi(f[1]), true);
        if (i) {
            int k = atoi(f[3]);
            wchar_t from[300];
            i->songs = 1;
            lstrcpynW(from, R(f[4]), N(from));
            if (!strcmp(f[2], "album")) { lstrcpynW(i->head, R(f[5]), N(i->head)); swprintf(i->sub, N(i->sub), L"%d song%ls, now in %ls", k, k == 1 ? L"" : L"s", from); }
            else { wcscpy(i->head, from); swprintf(i->sub, N(i->sub), L"%lsto %.300ls", !strcmp(f[2], "aside") ? L"Its tags don't say where it belongs. Moves, for you to check, " : !strcmp(f[2], "archive") ? L"It is not in an album's folder. Moves " : !strcmp(f[2], "cover") ? L"Its album is not here. Moves " : L"", R(f[5])); }
        }
    } else if (!strcmp(f[0], "album") && n > 6 && !strcmp(f[2], "open")) {
        const char *cut = strrchr(f[6], '/');
        item *i = item_of(atoi(f[1]), true);
        if (i) { lstrcpynW(i->head, W(f[5][0] ? f[5] : cut ? cut + 1 : f[6]), N(i->head)); lstrcpynW(i->sub, W(f[4]), N(i->sub)); }
    } else if (!strcmp(f[0], "found") && a->body) {
        item *i = item_of(atoi(f[1]), false);
        if (i) { free(i->pic); i->pic = a->body; i->size = a->size; a->body = NULL; if (i->bmp) ID2D1Bitmap_Release(i->bmp); i->bmp = NULL; }
    } else if (!strcmp(f[0], "moved") && n > 1) swprintf(result[step], N(result[step]), L"%d moved", done_n += atoi(f[1]));
    else if (!strcmp(f[0], "saved")) { static int k; k = wcsstr(result[step], L"saved") ? k + 1 : 1; swprintf(result[step], N(result[step]), L"%d saved", k); }
    else if (!strcmp(f[0], "unmoved") && n > 1) lstrcpynW(note, W(f[1]), N(note));
    else if (!strcmp(f[0], "undone") && n > 1) { if (atoi(f[1])) swprintf(count, N(count), L"%ls files moved back", W(f[1])); else wcscpy(count, L"There was nothing to undo"); }
    else if (!strcmp(f[0], "done") || !strcmp(f[0], "failed")) ended(f, n);
    again();
}

/* ---- drawing ---- */

static ID2D1Bitmap *disc[CD_LAYERS];
static unsigned disc_target;
static void discs_free(void) { for (int i = 0; i < CD_LAYERS; i++) { if (disc[i]) ID2D1Bitmap_Release(disc[i]); disc[i] = NULL; } }
static void cd(view *v, float x, float y, float r)
{
    enum { SIDE = 512 };
    if (!disc[0] || disc_target != v->target) {
        D2D1_BITMAP_PROPERTIES p = { { DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED }, 96, 96 };
        uint8_t *px = malloc(SIDE * SIDE * 4);
        discs_free();
        disc_target = v->target;
        for (int i = 0; px && i < CD_LAYERS; i++) { cd_draw(px, SIDE, (cd_layer)i); ID2D1RenderTarget_CreateBitmap(v->t, ((D2D1_SIZE_U){ SIDE, SIDE }), px, SIDE * 4, &p, &disc[i]); }
        free(px);
    }
    float a = (float)fmod(turned + (turns() && !still ? (now_s() - turning_since) * 150 : 0), 360) * 3.14159265f / 180, c = cosf(a), s = sinf(a), h = r / CD_PART;
    D2D1_RECT_F to = { x - h, y - h, x + h, y + h };
    D2D1_MATRIX_3X2_F was, turn = { ._11 = c, ._12 = s, ._21 = -s, ._22 = c, ._31 = x - c * x + s * y, ._32 = y - s * x - c * y };
    ID2D1RenderTarget_GetTransform(v->t, &was);
    for (int i = 0; i < CD_LAYERS; i++) if (disc[i]) {
        if (i == CD_DISC) ID2D1RenderTarget_SetTransform(v->t, &turn);
        ID2D1RenderTarget_DrawBitmap(v->t, disc[i], &to, 1, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR, NULL);
        ID2D1RenderTarget_SetTransform(v->t, &was);
    }
}
static void button(view *v, box b, int id, const wchar_t *name, bool main_)
{
    spot_add(v, b, id, 0, ROLE_BUTTON, name);
    float h = is_down(v, id, 0) ? 0.1f : is_hot(v, id, 0) ? 0.05f : 0;
    round_box(v, b, b.h / 2, main_ ? mix(rgba(0.2f, 0.48f, 0.95f, 1), grey(0, 1), h * 2) : fg(0.1f + h));
    text(v, b, name, 13, MEDIUM, CENTRE, main_ ? grey(1, 1) : fg(1));
}
static void tick(view *v, float x, float y, bool yes)
{
    round_box(v, at(x, y, 18, 18), 5, yes ? rgba(0.2f, 0.48f, 0.95f, 1) : fg(0.12f));
    if (yes) icon(v, x + 9, y + 9, 0xE73E, 11, grey(1, 1)); else round_line(v, at(x, y, 18, 18), 5, 1, fg(0.35f));
}
static ID2D1Bitmap *bitmap_of(view *v, item *i)   /* of this window's own: draw.c's are found by a song's path */
{
    enum { SIDE = 320 };
    if (i->bmp && i->target == v->target) return i->bmp;
    if (i->bmp) ID2D1Bitmap_Release(i->bmp);
    i->bmp = NULL; i->target = v->target;
    IWICImagingFactory *f = NULL; IWICStream *s = NULL; IWICBitmapDecoder *d = NULL; IWICBitmapFrameDecode *fr = NULL; IWICBitmapScaler *sc = NULL; IWICFormatConverter *cv = NULL;
    UINT w = 0, h = 0;
    if (SUCCEEDED(CoCreateInstance(&CLSID_WICImagingFactory, NULL, CLSCTX_INPROC_SERVER, &IID_IWICImagingFactory, (void **)&f)) && SUCCEEDED(IWICImagingFactory_CreateStream(f, &s))
        && SUCCEEDED(IWICStream_InitializeFromMemory(s, i->pic, (DWORD)i->size)) && SUCCEEDED(IWICImagingFactory_CreateDecoderFromStream(f, (IStream *)s, NULL, WICDecodeMetadataCacheOnDemand, &d))
        && SUCCEEDED(IWICBitmapDecoder_GetFrame(d, 0, &fr)) && SUCCEEDED(IWICBitmapFrameDecode_GetSize(fr, &w, &h)) && w && h && (double)w * h <= 50e6
        && SUCCEEDED(IWICImagingFactory_CreateBitmapScaler(f, &sc)) && SUCCEEDED(IWICBitmapScaler_Initialize(sc, (IWICBitmapSource *)fr, SIDE, SIDE, WICBitmapInterpolationModeFant))
        && SUCCEEDED(IWICImagingFactory_CreateFormatConverter(f, &cv)) && SUCCEEDED(IWICFormatConverter_Initialize(cv, (IWICBitmapSource *)sc, &GUID_WICPixelFormat32bppPBGRA, WICBitmapDitherTypeNone, NULL, 0, WICBitmapPaletteTypeCustom)))
        ID2D1RenderTarget_CreateBitmapFromWicBitmap(v->t, (IWICBitmapSource *)cv, NULL, &i->bmp);
    if (cv) IWICFormatConverter_Release(cv);
    if (sc) IWICBitmapScaler_Release(sc);
    if (fr) IWICBitmapFrameDecode_Release(fr);
    if (d) IWICBitmapDecoder_Release(d);
    if (s) IWICStream_Release(s);
    if (f) IWICImagingFactory_Release(f);
    return i->bmp;
}
static void bend(ID2D1GeometrySink *s, float cx, float cy, float r, float from, float to)   /* part of a circle, as curves of at most a quarter each */
{
    int n = (int)ceilf((to - from) / 90);
    float d = (to - from) / (float)n * 3.14159265f / 180, a = from * 3.14159265f / 180, k = 4.0f / 3 * tanf(d / 4) * r;
    for (int i = 0; i < n; i++, a += d) {
        float b = a + d;
        D2D1_BEZIER_SEGMENT z = { { cx + r * cosf(a) - k * sinf(a), cy + r * sinf(a) + k * cosf(a) }, { cx + r * cosf(b) + k * sinf(b), cy + r * sinf(b) - k * cosf(b) }, { cx + r * cosf(b), cy + r * sinf(b) } };
        ID2D1GeometrySink_AddBezier(s, &z);
    }
}
static void strokes(view *v, float x, float y, float size, const char *p, float wide, ink c)   /* one string of steps.h */
{
    ID2D1Factory *f;
    ID2D1PathGeometry *g = NULL;
    ID2D1GeometrySink *s = NULL;
    ID2D1StrokeStyle *round = NULL;
    D2D1_STROKE_STYLE_PROPERTIES how = { D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_ROUND, D2D1_CAP_STYLE_ROUND, D2D1_LINE_JOIN_ROUND, 10, D2D1_DASH_STYLE_SOLID, 0 };
    float k = size / 48;
    bool in = false;
    if (!*p) return;
    ID2D1RenderTarget_GetFactory(v->t, &f);
    if (SUCCEEDED(ID2D1Factory_CreatePathGeometry(f, &g)) && SUCCEEDED(ID2D1PathGeometry_Open(g, &s))) {
        while (*p) {
            char what = *p++, *e;
            float a[6] = { 0 };
            for (int i = 0; i < 6 && (strtof(p, &e), e != p); i++) { a[i] = strtof(p, &e) * k; p = e; }
            while (*p == ' ') p++;
            D2D1_POINT_2F to = { x + a[0], y + a[1] };
            if (what == 'A') to = (D2D1_POINT_2F){ to.x + a[2] * cosf(a[3] / k * 3.14159265f / 180), to.y + a[2] * sinf(a[3] / k * 3.14159265f / 180) }; else if (what == 'O') to.x += a[2];
            if (what == 'M' || what == 'O' || what == 'A') { if (in) ID2D1GeometrySink_EndFigure(s, D2D1_FIGURE_END_OPEN); ID2D1GeometrySink_BeginFigure(s, to, D2D1_FIGURE_BEGIN_HOLLOW); in = true; }
            if (what == 'L') ID2D1GeometrySink_AddLine(s, to);
            if (what == 'C') { D2D1_BEZIER_SEGMENT z = { to, { x + a[2], y + a[3] }, { x + a[4], y + a[5] } }; ID2D1GeometrySink_AddBezier(s, &z); }
            if (what == 'O') bend(s, x + a[0], y + a[1], a[2], 0, 360);
            if (what == 'A') bend(s, x + a[0], y + a[1], a[2], a[3] / k, a[4] / k);
            if (what == 'Z' || what == 'O') { ID2D1GeometrySink_EndFigure(s, D2D1_FIGURE_END_CLOSED); in = false; }
        }
        if (in) ID2D1GeometrySink_EndFigure(s, D2D1_FIGURE_END_OPEN);
        if (SUCCEEDED(ID2D1GeometrySink_Close(s)) && SUCCEEDED(ID2D1Factory_CreateStrokeStyle(f, &how, NULL, 0, &round))) {
            ID2D1SolidColorBrush_SetColor(v->b, &c);
            ID2D1RenderTarget_DrawGeometry(v->t, (ID2D1Geometry *)g, (ID2D1Brush *)v->b, wide * k, round);
        }
    }
    if (round) ID2D1StrokeStyle_Release(round);
    if (s) ID2D1GeometrySink_Release(s);
    if (g) ID2D1PathGeometry_Release(g);
    ID2D1Factory_Release(f);
}
static void step_icon_at(view *v, float x, float y, float size, int step_, float a)
{
    const step_icon *i = &STEP_ICON[step_];
    ink line = dark ? rgba(0.78f, 0.76f, 0.96f, a) : rgba(0.18f, 0.165f, 0.43f, a), faint = line, gold = dark ? rgba(0.91f, 0.785f, 0.447f, a) : rgba(0.79f, 0.635f, 0.247f, a);
    faint.a *= 0.7f;
    strokes(v, x, y, size, i->line, 2.6f, line); strokes(v, x, y, size, i->faint, 2.6f, faint); strokes(v, x, y, size, i->gold, 3, gold);
}
static ink key_back(void) { return mix(wash(), rgba(1, 1, 1, 1), dark ? 0.12f : 0.45f); }
static void switches(view *v, box b)
{
    for (int i = 0; i < STEPS; i++) {
        box r = { b.x, b.y + 52 * (float)i, b.w, 52 };
        bool now = step == i && is != IDLE;
        spot *s = spot_add(v, r, T_SWITCH, i, ROLE_CHECK, STEP[i].name);
        s->on = on[i];
        if (is_hot(v, T_SWITCH, i)) round_box(v, inset(r, 1), 8, fg(0.05f));
        switch_box(v, r.x + 8, r.y + 16, on[i]);
        step_icon_at(v, r.x + 54, r.y + 10, 32, i, on[i] ? 1 : 0.45f);
        text(v, at(r.x + 100, r.y + 7, r.w - 220, 20), STEP[i].name, 14, SEMIBOLD, LEFT, fg(1));
        text(v, at(r.x + 100, r.y + 26, r.w - 108, 18), STEP[i].about, 12, REGULAR, LEFT, fg(0.65f));
        text(v, at(r.x + r.w - 128, r.y + 7, 120, 20), now ? L"Looking\u2026" : result[i], 12, REGULAR, RIGHT, fg(0.6f));
    }
    if (is == IDLE && tidy_there()) button(v, at(b.x + 100, b.y + 52 * STEPS + 10, 118, 28), T_KEY, L"Discogs Key\u2026", false);
    if (is == IDLE) para(v, b.x + 100, b.y + 52 * STEPS + 48, b.w - 108, L"Fix tags and Covers search MusicBrainz. If you add a key, Covers also searches Discogs. They send only the names of artists and albums, never your music files.", 12, REGULAR, LEFT, 4, fg(0.65f));
}
static void key_draw(view *v, box b)
{
    static const wchar_t *const SAYS[] = { L"One moment\u2026", L"You haven't added a key yet.", L"You have a saved key. A new key replaces it.", L"The key works and is saved.", L"Discogs doesn't accept that key. Nothing was changed.", L"The key is saved, but Discogs can't be reached now to check it.", L"That didn't work. Please try again." };
    static HFONT font;
    static float font_k;
    float x = b.x + 8, w = fminf(b.w - 16, 460), y = b.y, k = v->dpi / 96;
    bool bad = key_is == K_REFUSED || key_is == K_FAILED;
    text(v, at(x, y, w, 24), L"Discogs key", 16, SEMIBOLD, LEFT, fg(1));
    para(v, x, y + 30, w, L"Discogs has covers that MusicBrainz doesn't. It is free, but you need your own key.", 13, REGULAR, LEFT, 2, fg(0.75f));
    text(v, at(x, y + 84, w, 20), L"1.  Sign in at Discogs and press \u201cGenerate new token\u201d.", 13, MEDIUM, LEFT, fg(1));
    button(v, at(x, y + 110, 150, 28), T_KEY_WEB, L"Open discogs.com", false);
    text(v, at(x, y + 156, w, 20), L"2.  Copy the token and paste it here.", 13, MEDIUM, LEFT, fg(1));
    box f = { x, y + 182, w, 34 };
    spot_add(v, f, T_KEY_FIELD, 0, ROLE_BUTTON, L"Discogs token");
    round_box(v, f, 8, key_back());
    round_line(v, f, 8, 1, fg(0.2f));
    if (key_edit) {
        if (font_k != k) {
            HFONT was = font;
            font = CreateFontW(-(int)(14 * k + 0.5f), 0, 0, 0, FW_NORMAL, 0, 0, 0, DEFAULT_CHARSET, 0, 0, CLEARTYPE_QUALITY, 0, L"Segoe UI");
            font_k = k;
            SendMessageW(key_edit, WM_SETFONT, (WPARAM)font, FALSE);
            if (was) DeleteObject(was);
        } else if ((HFONT)SendMessageW(key_edit, WM_GETFONT, 0, 0) != font) SendMessageW(key_edit, WM_SETFONT, (WPARAM)font, FALSE);
        RECT was, want = { (LONG)((f.x + 12) * k), (LONG)((f.y + 7) * k), (LONG)((f.x + f.w - 12) * k), (LONG)((f.y + 28) * k) };
        GetWindowRect(key_edit, &was);
        MapWindowPoints(NULL, tidy_win, (POINT *)&was, 2);
        if (memcmp(&was, &want, sizeof was)) SetWindowPos(key_edit, HWND_TOP, want.left, want.top, want.right - want.left, want.bottom - want.top, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    }
    button(v, at(x, y + 230, 90, 32), T_KEY_SAVE, L"Save", true);
    if (key_there) button(v, at(x + 100, y + 230, 110, 32), T_KEY_REMOVE, L"Remove Key", false);
    button(v, at(x + w - 80, y + 230, 80, 32), T_KEY_BACK, L"Back", false);
    text(v, at(x, y + 276, w, 20), SAYS[key_is], 13, MEDIUM, LEFT, bad ? rgba(dark ? 1 : 0.6f, dark ? 0.75f : 0.35f, dark ? 0.3f : 0, 1) : fg(1));
    para(v, x, y + 304, w, L"Windows saves the key with your other passwords. ETA sends it only to Discogs.", 12, REGULAR, LEFT, 2, fg(0.6f));
}
static void review(view *v, box b)
{
    int ticked = 0, files = 0, rows = 0;
    bool pics = step == COVERS;
    for (int i = 0; i < nitems; i++) if (items[i].under) continue; else if (rows++, items[i].on) { ticked++; files += items[i].songs; }
    text(v, at(b.x + 8, b.y, b.w - 130, 24), pics ? F(L"%d cover%ls found. Clear the ones that are wrong.", nitems, nitems == 1 ? L"" : L"s") : step == FIX ? L"This adds only what is missing. It keeps the originals." : step == UNPACK ? L"The music goes to Unsorted/Unpacked. You can sort it next." : step == DOUBLES ? L"You have two copies of these. Nothing is deleted." : step == MERGE ? L"These folders hold parts of one album. Nothing is overwritten." : part == 0 ? L"Each album moves to its artist's folder. Nothing is overwritten." : part == 1 ? L"The albums of these covers are in another folder" : L"These folders have no music. They move to Unsorted.", 14, SEMIBOLD, LEFT, fg(1));
    button(v, at(b.x + b.w - 108, b.y, 100, 24), T_ALL, ticked == rows ? L"Clear All" : L"Select All", false);
    box l = { b.x, b.y + 32, b.w, b.h - 32 - 44 };
    int across = pics ? (int)fmaxf(1, (l.w - 14) / 132) : 1;
    float each = pics ? 172 : 48;
    clip_push(v, l);
    for (int i = 0; i < nitems; i++) {
        item *t = &items[i];
        float y = l.y + each * (float)(i / across) - scrolled;
        if (y > l.y + l.h || y + each < l.y) continue;
        box r = pics ? at(l.x + 4 + 132 * (float)(i % across), y, 128, each - 4) : at(l.x, y, l.w - 14, each - 2);
        if (t->under) {   /* narrower, and in the shade when its folder isn't ticked */
            float a = items[t->under - 1].on ? 1 : 0.5f;
            fill(v, at(r.x + 46, r.y + 2, 2, r.h - 4), fg(0.15f));
            text(v, at(r.x + 60, r.y + 5, r.w - 68, 19), t->head, 12, REGULAR, LEFT, fg(0.85f * a));
            text(v, at(r.x + 60, r.y + 22, r.w - 68, 18), t->sub, 12, REGULAR, LEFT, fg(0.6f * a));
            continue;
        }
        spot *s = spot_add(v, r, T_TICK, i, ROLE_CHECK, t->head);
        s->on = t->on;
        lstrcpynW(s->tip, t->sub, N(s->tip));
        if (is_hot(v, T_TICK, i)) round_box(v, r, 8, fg(0.07f));
        if (pics) {
            box p = { r.x + 6, r.y + 6, 116, 116 };
            ID2D1Bitmap *m = bitmap_of(v, t);
            D2D1_RECT_F to = { p.x, p.y, p.x + p.w, p.y + p.h };
            fill(v, p, fg(0.1f));
            if (m) ID2D1RenderTarget_DrawBitmap(v->t, m, &to, t->on ? 1 : 0.35f, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR, NULL);
            tick(v, p.x + p.w - 22, p.y + 4, t->on);
            text(v, at(r.x + 6, r.y + 126, 116, 18), t->head, 12, MEDIUM, LEFT, fg(1));
            text(v, at(r.x + 6, r.y + 143, 116, 18), t->sub, 11, REGULAR, LEFT, fg(0.6f));
        } else {
            tick(v, r.x + 8, r.y + 14, t->on);
            text(v, at(r.x + 38, r.y + 5, r.w - 46, 19), t->head, 13, MEDIUM, LEFT, fg(1));
            text(v, at(r.x + 38, r.y + 23, r.w - 46, 18), t->sub, 12, REGULAR, LEFT, t->doubt ? rgba(dark ? 1 : 0.6f, dark ? 0.75f : 0.35f, dark ? 0.3f : 0, 1) : fg(0.6f));
        }
    }
    clip_pop(v);
    scroll_bar(v, at(l.x + l.w - 10, l.y, 10, l.h), &scrolled, all_high = each * ceilf((float)nitems / (float)across), T_SCROLL);
    if (is != REVIEW) return;
    float y = b.y + b.h - 34;
    button(v, at(b.x + b.w - 208, y, 200, 34), ticked ? T_DO : T_SKIP, !ticked ? L"Go On" : pics ? F(L"Save %d Cover%ls", ticked, ticked == 1 ? L"" : L"s") : step == UNPACK ? F(L"Unpack %d", ticked) : step == FIX ? F(L"Write %d Song%ls", files, files == 1 ? L"" : L"s") : step == SORT ? F(L"Move %d", ticked) : F(L"Move %d File%ls", files, files == 1 ? L"" : L"s"), true);
    if (ticked) button(v, at(b.x + b.w - 318, y, 100, 34), T_SKIP, L"Skip", false);
}
static void paint(void)
{
    view *v = &T;
    if (!view_begin(v, wash())) return;
    float x = 130, r = 84;
    cd(v, x, 24 + r, r);
    text(v, at(10, 204, 240, 24), head[0] ? head : L"Ready", 16, SEMIBOLD, CENTRE, fg(1));
    para(v, 20, 230, 220, is == REVIEW ? L"Check the list, then choose" : count[0] ? count : L"Nothing changes until you press Start", 12, REGULAR, CENTRE, 2, fg(0.65f));
    para(v, 20, 266, 220, L"Warning: you could lose music. Make a backup before you start.", 12, SEMIBOLD, CENTRE, 2, rgba(dark ? 1 : 0.6f, dark ? 0.75f : 0.35f, dark ? 0.3f : 0, 1));
    button(v, at(x - 60, 308, 120, 34), T_START, is == IDLE ? L"Start" : stopping ? L"Stopping\u2026" : L"Stop", is == IDLE);
    if (is == IDLE) button(v, at(x - 70, 350, 140, 28), T_UNDO, L"Undo Last Move", false);
    if (note[0]) para(v, 20, 388, 220, note, 12, REGULAR, CENTRE, 5, rgba(dark ? 1 : 0.6f, dark ? 0.75f : 0.35f, dark ? 0.3f : 0, 1));
    wchar_t *cut = wcsrchr(folder, '\\');
    box f = { 20, v->h_ - 48, 220, 32 };
    if (is == IDLE) { spot *s = spot_add(v, f, T_FOLDER, 0, ROLE_BUTTON, L"Choose the folder"); lstrcpynW(s->tip, folder, N(s->tip)); if (is_hot(v, T_FOLDER, 0)) round_box(v, f, 8, fg(0.08f)); }
    icon(v, f.x + 18, f.y + 16, 0xE8B7, 15, fg(0.8f));
    text(v, at(f.x + 36, f.y, f.w - 44, f.h), folder[0] ? cut && cut[1] ? cut + 1 : folder : L"Choose a folder", 13, MEDIUM, LEFT, fg(1));
    fill(v, at(260, 16, 1, v->h_ - 32), fg(0.12f));
    box right = { 272, 20, v->w - 288, v->h_ - 36 };
    if (key_page) key_draw(v, right); else if (nitems && (is == REVIEW || is == DOING)) review(v, right); else switches(v, right);
    view_end(v);
    access_focus(v);
}

/* ---- what clicks do ---- */

static void choose(void)
{
    const wchar_t *t[24];
    static wchar_t names[20][300];
    int ids[24], n = 0;
    for (int i = 0; lib && i < lib->nfolders && i < 20; i++) { t[n] = wide(lib->folders[i], names[i], 300); ids[n++] = 10 + i; }
    if (n) { t[n] = NULL; ids[n++] = 0; }
    t[n] = L"Another Folder\u2026"; ids[n++] = 1;
    int r = menu(tidy_win, t, ids, n);
    if (r >= 10) lstrcpynW(folder, names[r - 10], N(folder));
    if (r == 1) {
        char **p = NULL;
        int m = pick_paths(true, &p);
        if (m) wide(p[0], folder, N(folder));
        for (int i = 0; i < m; i++) free(p[i]);
        free(p);
    }
}
void tidy_press(int id, int arg)
{
    char f[LONG_PATH * 3];
    int ticked = 0, rows = 0;
    switch (id) {
    case T_KEY: key_open(); break;
    case T_KEY_WEB: ShellExecuteW(tidy_win, L"open", L"https://www.discogs.com/settings/developers", NULL, NULL, SW_SHOWNORMAL); break;
    case T_KEY_FIELD: if (key_edit) SetFocus(key_edit); break;
    case T_KEY_SAVE: key_save(); break;
    case T_KEY_REMOVE: if (key_there && !eng) key_order(K_REMOVE, ""); break;
    case T_KEY_BACK: key_close(); break;
    case T_START:
        key_close();
        if (is == IDLE) start();
        else if (is == REVIEW) { wcscpy(result[step], L"Skipped"); finish(L"Stopped", L"Earlier changes stay"); }
        else if (!stopping) { stopping = true; engine_send(eng, "stop", NULL); }
        break;
    case T_SWITCH:
        if (arg < 0 || arg >= STEPS) break;
        on[arg] = !on[arg];
        set_setting(STEP[arg].key, on[arg]);
        if (is == IDLE) result[arg][0] = 0;
        break;
    case T_TICK: if (is == REVIEW && arg >= 0 && arg < nitems) items[arg].on = !items[arg].on; break;
    case T_ALL:
        if (is != REVIEW) break;
        for (int i = 0; i < nitems; i++) { ticked += items[i].on; rows += !items[i].under; }
        for (int i = 0; i < nitems; i++) items[i].on = ticked != rows && !items[i].under;
        break;
    case T_DO: if (is == REVIEW) do_it(); break;
    case T_SKIP: if (is == REVIEW) { if (!done_n) wcscpy(result[step], L"Skipped"); next_step(true); } break;
    case T_FOLDER: if (is == IDLE) choose(); break;
    case T_UNDO:
        if (is != IDLE || !folder[0]) break;
        key_close();
        if (MessageBoxW(tidy_win, L"This moves the files from the last move back. It puts back one .zip file at a time.\n\nUndo it?", L"Undo Last Move", MB_OKCANCEL | MB_ICONQUESTION) != IDOK) break;
        if (!(eng = engine_start(engine_exe(), hears, NULL))) { wcscpy(head, L"ETA Meta didn't start"); break; }
        note[0] = 0; wait_for = 0; step = -1;
        wcscpy(head, L"Undo"); wcscpy(count, L"Putting files back");
        ORDER("undo", utf8(folder, f, sizeof f));
        enter(DOING);
        break;
    }
    again();
}
static LRESULT CALLBACK proc(HWND h, UINT msg, WPARAM wp, LPARAM lp)
{
    float k = T.dpi > 0 ? 96 / T.dpi : 1, x = (float)(short)LOWORD(lp) * k, y = (float)(short)HIWORD(lp) * k;
    spot *s;
    switch (msg) {
    case WM_ANSWER: { answer *a = (answer *)lp; hear(a); answer_free(a); return 0; }
    case WM_TIMER: again(); return 0;
    case WM_CTLCOLOREDIT: {
        static HBRUSH b;
        ink c = key_back();
        COLORREF q = RGB((int)(c.r * 255 + 0.5f), (int)(c.g * 255 + 0.5f), (int)(c.b * 255 + 0.5f));
        if (b) DeleteObject(b);
        b = CreateSolidBrush(q);
        SetBkColor((HDC)wp, q);
        SetTextColor((HDC)wp, dark ? RGB(255, 255, 255) : RGB(13, 13, 13));
        return (LRESULT)b;
    }
    case WM_ERASEBKGND: return 1;
    case WM_SIZE: again(); return 0;
    case WM_PAINT: { PAINTSTRUCT p; BeginPaint(h, &p); paint(); EndPaint(h, &p); return 0; }
    case WM_GETMINMAXINFO: { int d = (int)GetDpiForWindow(h); ((MINMAXINFO *)lp)->ptMinTrackSize = (POINT){ MulDiv(660, d, 96), MulDiv(540, d, 96) }; return 0; }
    case WM_DPICHANGED: { const RECT *r = (const RECT *)lp; SetWindowPos(h, NULL, r->left, r->top, r->right - r->left, r->bottom - r->top, SWP_NOZORDER | SWP_NOACTIVATE); return 0; }
    case WM_MOUSEMOVE: {
        TRACKMOUSEEVENT t = { sizeof t, TME_LEAVE, h, 0 };
        TrackMouseEvent(&t);
        if (T.down_id == T_SCROLL) { for (int i = 0; i < T.nspots; i++) if (T.spots[i].id == T_SCROLL) { scroll_drag(T.spots[i].b, &scrolled, all_high, y); again(); break; } return 0; }
        s = spot_at(&T, x, y);
        int id = s ? s->id : 0, arg = s ? s->arg : 0;
        if (id != T.hot_id || arg != T.hot_arg) { T.hot_id = id; T.hot_arg = arg; again(); }
        return 0;
    }
    case WM_MOUSELEAVE: T.hot_id = 0; again(); return 0;
    case WM_MOUSEWHEEL: scrolled -= (float)(short)HIWORD(wp) / 120 * 72; again(); return 0;   /* scroll_bar keeps it in its limits */
    case WM_LBUTTONDOWN: case WM_LBUTTONDBLCLK:
        T.ring = false;
        s = spot_at(&T, x, y);
        T.down_id = s && !s->off ? s->id : 0; T.down_arg = s ? s->arg : 0;
        if (T.down_id) SetCapture(h);
        again();
        return 0;
    case WM_LBUTTONUP: {
        int was = T.down_id, arg = T.down_arg;
        T.down_id = 0;
        ReleaseCapture();
        s = spot_at(&T, x, y);
        if (was && was != T_SCROLL && s && s->id == was && s->arg == arg) tidy_press(was, arg);
        again();
        return 0;
    }
    case WM_CAPTURECHANGED: if (T.down_id) { T.down_id = 0; again(); } return 0;
    case WM_KEYDOWN: if (tab_key(&T, wp)) { again(); return 0; } break;
    case WM_GETOBJECT: { LRESULT r = access_object(&T, wp, lp); if (r) return r; break; }
    case WM_APP_PRESS: tidy_press((int)wp, (int)lp); return 0;
    case WM_CLOSE:
        if (is == DOING && MessageBoxW(h, L"Files are being moved. Stop, and put them back?", L"Tidy Up Library (Beta)", MB_OKCANCEL | MB_ICONWARNING | MB_DEFBUTTON2) != IDOK) return 0;
        tidy_end();
        return 0;
    }
    return DefWindowProcW(h, msg, wp, lp);
}
void tidy_end(void)
{
    if (!tidy_win) return;
    KillTimer(tidy_win, 1);
    key_close();
    finish(L"", L"");
    note[0] = 0;
    HWND h = tidy_win;
    tidy_win = NULL;
    DestroyWindow(h);
    discs_free();
    view_free(&T);
    free(T.spots);
    memset(&T, 0, sizeof T);
}
void tidy_show(void)   /* starts nothing but the window */
{
    static bool known;
    if (tidy_win) { ShowWindow(tidy_win, IsIconic(tidy_win) ? SW_RESTORE : SW_SHOW); SetForegroundWindow(tidy_win); return; }
    if (!known) {
        WNDCLASSEXW c = { .cbSize = sizeof c, .style = CS_DBLCLKS, .lpfnWndProc = proc, .hInstance = GetModuleHandleW(NULL), .hIcon = app_icon, .hCursor = LoadCursorW(NULL, IDC_ARROW), .lpszClassName = L"EtaTidy" };
        known = RegisterClassExW(&c);
    }
    for (int i = 0; i < STEPS; i++) { on[i] = setting(STEP[i].key, 1); result[i][0] = 0; }
    if (!folder[0] && lib && lib->nfolders == 1) wide(lib->folders[0], folder, N(folder));
    int d = (int)GetDpiForSystem();
    tidy_win = CreateWindowExW(0, L"EtaTidy", L"Tidy Up Library (Beta)", WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN, CW_USEDEFAULT, CW_USEDEFAULT, MulDiv(840, d, 96), MulDiv(560, d, 96), NULL, NULL, GetModuleHandleW(NULL), NULL);
    if (!tidy_win) return;
    BOOL black = dark;
    DwmSetWindowAttribute(tidy_win, 20, &black, sizeof black);
    T.h = tidy_win;
    ShowWindow(tidy_win, SW_SHOW);
}
