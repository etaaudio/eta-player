/* bae/addon.c on real files: which signatures it takes, what it keeps when a new add-on isn't right, and a real library through the commands. tests/bae_signed.sh runs it.
 * SPDX-License-Identifier: MIT */
#include "../bae/addon.c"
#include "../bae/controls.h"
#include <assert.h>
#include <stdio.h>

static uint8_t *file(const char *path, size_t *n)
{
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); exit(2); }
    uint8_t *b = malloc(1 << 24);
    *n = fread(b, 1, 1 << 24, f);
    fclose(f);
    return b;
}
static void be(FILE *f, uint32_t v) { for (int k = 24; k >= 0; k -= 8) fputc((int)(v >> k & 255), f); }
static void hex(const char *h, uint8_t *out, size_t n) { for (size_t i = 0; i < n; i++) { unsigned v; assert(sscanf(h + 2 * i, "%2x", &v) == 1); out[i] = (uint8_t)v; } }
static bool has(const char *r, const char *what) { return strstr(r, what) != NULL; }

int main(int argc, char **argv)
{
    const char *what = argc > 1 ? argv[1] : "";
    size_t n;
    if (!strcmp(what, "cd") && argc > 4) {   /* cd <SHA256SUMS> <the SHA-256 of each page, hex> <log2 of the page> <out>: codesign's CodeDirectory */
        free(file(argv[2], &n));
        uint32_t slots = (uint32_t)strlen(argv[3]) / 64, at = 44 + 11;
        FILE *f = fopen(argv[5], "wb");
        be(f, 0xfade0c02); be(f, at + 32 * slots); be(f, 0x20001); be(f, 0); be(f, at); be(f, 44); be(f, 0); be(f, slots); be(f, (uint32_t)n);
        fputc(32, f); fputc(2, f); fputc(0, f); fputc(atoi(argv[4]), f); be(f, 0);
        fwrite("SHA256SUMS", 1, 11, f);
        for (uint32_t i = 0; i < slots; i++) { uint8_t h[32]; hex(argv[3] + 64 * i, h, 32); fwrite(h, 1, 32, f); }
        return fclose(f);
    }
    if (!strcmp(what, "wrap") && argc > 4) {   /* wrap <CodeDirectory> <CMS> <out>: codesign's detached signature */
        size_t m;
        uint8_t *cd = file(argv[2], &n), *cms = file(argv[3], &m);
        FILE *f = fopen(argv[4], "wb");
        be(f, 0xfade0cc0); be(f, (uint32_t)(28 + n + 8 + m)); be(f, 2); be(f, 0); be(f, 28); be(f, 0x10000); be(f, (uint32_t)(28 + n));
        fwrite(cd, 1, n, f); be(f, 0xfade0b01); be(f, (uint32_t)(8 + m)); fwrite(cms, 1, m, f);
        return fclose(f);
    }
    if (!strcmp(what, "codesign") && argc > 2) {   /* codesign <file>: what codesign itself made with ETA's key, of a library that isn't here: its CMS is ETA's, and only of its CodeDirectory */
        uint8_t *b = file(argv[2], &n);
        uint32_t ncd = 0, ncms = 0;
        const uint8_t *cd = blob(b, n, u32(b + 16), 0xfade0c02, &ncd), *cms = blob(b, n, u32(b + 24), 0xfade0b01, &ncms);
        assert(cd && cms && cms_by(cms + 8, ncms - 8, cd, ncd, ADDON_ETA.sha256));
        uint8_t other[32];
        memcpy(other, ADDON_ETA.sha256, 32); other[31] ^= 1;
        assert(!cms_by(cms + 8, ncms - 8, cd, ncd, other));
        b[u32(b + 16) + 60] ^= 1;
        assert(!cms_by(cms + 8, ncms - 8, cd, ncd, ADDON_ETA.sha256));
        return 0;
    }
    if (argc < 4) return 2;
    addon_signer by = { { 0 }, NULL };   /* the test's own certificate; no codesign, which it has no key for */
    bool eta = !strcmp(argv[3], "eta");
    if (!eta) hex(argv[3], by.sha256, 32);
    const addon_signer *who = eta ? NULL : &by;
    const char *bad = NULL;
    if (!strcmp(what, "check")) bad = addon_bad(argv[2], who);   /* check <folder> <fingerprint, or eta> */
    else if (!strcmp(what, "install") && argc > 4) bad = addon_install(argv[2], argv[4], who);   /* install <downloaded> <fingerprint> <folder> */
    else if (!strcmp(what, "load") && argc > 4) {   /* load <folder> <fingerprint> <a WAV>: BAE's own library */
        static bae_tone T;
        static char line[8000], r[8000];
        char set[2 * sizeof(bae_settings) + 1];
        bae_settings s = bae_first();
#define DO(...) (snprintf(line, sizeof line, __VA_ARGS__), bae_command(&T, line, r, sizeof r, who), printf("     %.150s\n", r))
#define HEX() for (size_t i = 0; i < sizeof s; i++) snprintf(set + 2 * i, 3, "%02x", ((uint8_t *)&s)[i])
        HEX();
        DO("link\t%s\t%s", argv[2], set);
        assert(has(r, "\"ok\":true,\"link\":\"http") && !T.lib.file);   /* loaded for it, and gone again */
        DO("preset\t%s\tnonsense", argv[2]);
        assert(has(r, "\"ok\":false") && !T.lib.file);
        s.bmode = 1; s.sat_on = 1; s.gain_db = -3; s.feed = BAE_FEED_STRONG; HEX();
        DO("link\t%s\t%s", argv[2], set);
        char link[1200] = "", plain[1200] = "";
        assert(sscanf(r, "{\"ok\":true,\"link\":\"%1199[^\"]", link) == 1);
        s.feed = BAE_FEED_OFF; HEX();
        DO("link\t%s\t%s", argv[2], set);
        assert(sscanf(r, "{\"ok\":true,\"link\":\"%1199[^\"]", plain) == 1 && !strcmp(link, plain));   /* BAE's own crossfeed isn't in one either */
        DO("preset\t%s\t%s", argv[2], link);
        bae_settings back;
        assert(has(r, "\"settings\":\""));
        hex(strstr(r, "settings\":\"") + 11, (uint8_t *)&back, sizeof back);
        assert(back.bmode && back.sat_on && back.feed == BAE_FEED_OFF);
        bae_settings mine = bae_first();
        mine.gain_db = -3; mine.conv_on = 1;
        bae_take(&mine, &back);
        assert(mine.bmode && mine.sat_on && mine.gain_db == -3 && mine.conv_on);   /* links have no gain and no response */
        s.conv_on = 1; s.conv_norm = 0; s.harm_kind = 1; s.drive_db = 12; s.gain_db = 20; s.guard = 0; HEX();
        DO("on\t%s\t%s\t%s", argv[2], set, argv[4]);
        assert(has(r, "\"response\":\"") && T.on && T.lib.file && T.s.feed == BAE_FEED_OFF && T.s.os == BAE_OS_AUTO);
        assert(T.ir);
        DO("on\t%s\t%s\t%s/SHA256SUMS", argv[2], set, argv[2]);
        assert(has(r, "\"no_response\"") && T.on && !T.ir);   /* no WAV: the one before doesn't go on under its name */
        DO("on\t%s\t%s\t%s", argv[2], set, argv[4]);
        assert(T.ir && T.tail > 0);
        bae_open(&T, 48000);
        double v[2 * BAE_PIECE], most = 0, dc = 0;
        bool whole[BAE_PIECE];
        for (uint32_t p = 0; p < 300; p++) {   /* everything on, 20 dB of gain, no guard of its own: the player's holds */
            for (uint32_t i = 0; i < BAE_PIECE; i++) { v[2 * i] = 0.7 * sin(0.0131 * (p * BAE_PIECE + i)); v[2 * i + 1] = 0; whole[i] = true; }
            bae_run(&T, v, whole, BAE_PIECE);
            for (uint32_t i = 0; i < BAE_PIECE; i++) { most = fmax(most, fmax(fabs(v[2 * i]), fabs(v[2 * i + 1]))); assert(!whole[i] && fabs(v[2 * i + 1]) < 0.01); if (p >= 200) dc += v[2 * i] / (100 * BAE_PIECE); }
        }
        printf("     every effect at once: peak %.3f, DC %.5f\n", most, dc);
        assert(most <= BAE_CEILING + 1e-9 && most > 0.5 && fabs(dc) < 0.01);
        DO("off");
        for (uint32_t p = 0; p < 10; p++) bae_run(&T, v, whole, BAE_PIECE);
        assert(!strcmp(bae_now(&T), "off") && !T.lib.file && !T.made);   /* off: it isn't even in memory */
        s.gain_db = 99; HEX();
        DO("on\t%s\t%s\t", argv[2], set);
        assert(has(r, "\"ok\":false") && !T.on && !T.lib.file);
        s = bae_first(); HEX();
        DO("on\t%s\t%s\t%s/nothing.wav", argv[2], set, argv[2]);
        assert(has(r, "\"ok\":true,\"no_response\"") && T.on);
        bae_close(&T);
        DO("off");
        assert(!T.lib.file);
    } else return 2;
    if (bad) printf("%s\n", bad);
    return bad != NULL;
}
