/* The BAE add-on: is it from ETA, into its folder, into this process, and the commands for it. SPDX-License-Identifier: MIT
 *
 * SHA256SUMS.sig is what `codesign --detached` made of SHA256SUMS (bae-core's packaging/verify.sh describes the format): a CodeDirectory with the SHA-256 of every page of
 * SHA256SUMS, and a CMS signature of that CodeDirectory. ETA's certificate is self-signed, so it is known by its fingerprint and not by who vouches for it. The system's
 * own cryptography does the work: Security on a Mac, crypt32 on Windows. */
#include "addon.h"
#include "tone.h"
#include "command.h"
#include <errno.h>
#include <stdio.h>
#ifdef _WIN32
#include "../windows/util.h"
#include <wincrypt.h>
#include <bcrypt.h>
#include <io.h>
#include <fcntl.h>
#else
#include <CommonCrypto/CommonDigest.h>
#include <Security/Security.h>
#include <dlfcn.h>
#include <sys/stat.h>
#include <unistd.h>
#endif

/* "ETA Audio 2026", which signs every release of bae-core's. No add-on was ever released with the certificate before it, so that one isn't taken. */
const addon_signer ADDON_ETA = { { 0x3B, 0xF3, 0x12, 0x67, 0x79, 0x69, 0xD1, 0x55, 0x2D, 0xE0, 0x1A, 0x63, 0x41, 0xFF, 0xDB, 0xEB, 0x2A, 0xC8, 0x9A, 0x68, 0x21, 0x45, 0x1B, 0xF5, 0x67, 0x0A, 0xA0, 0xBE, 0xD0, 0x1B, 0xC8, 0xEB },
                                 "certificate leaf = H\"48a4735c8131177a6f307f8d9c975eee827bbfd6\"" };   /* the same certificate: codesign's language has only its SHA-1 */

static const char NOT_ETA[] = "The BAE add-on isn't signed by ETA.", DAMAGED[] = "The BAE add-on is damaged.", MISSING[] = "The BAE add-on isn't complete.";
static const char *const FILES[] = { "SHA256SUMS", "SHA256SUMS.sig", BAE_ADDON_LIB, "version" };
enum { PATH = 3 * 1024 + 40 };

/* ---- files ---- */

static bool in_folder(const char *folder, const char *name, char out[PATH]) { int n = snprintf(out, PATH, "%s/%s", folder, name); return n > 0 && n < PATH; }
static FILE *opened(const char *path)
{
#ifdef _WIN32
    wchar_t w[LONG_PATH];
    HANDLE h = CreateFileW(wide(path, w, LONG_PATH), GENERIC_READ, FILE_SHARE_READ, NULL, OPEN_EXISTING, 0, NULL);   /* while it is open nobody changes it */
    int fd = h == INVALID_HANDLE_VALUE ? -1 : _open_osfhandle((intptr_t)h, _O_RDONLY | _O_BINARY);
    return fd < 0 ? NULL : _fdopen(fd, "rb");
#else
    return fopen(path, "rb");
#endif
}
/* All of a file, to free. NULL: it can't be read, is empty, or has more than most bytes. */
static uint8_t *all_of(FILE *f, size_t most, size_t *n)
{
    uint8_t *b = NULL;
    *n = 0;
    if (f && !fseek(f, 0, SEEK_END)) {
        long size = ftell(f);
        rewind(f);
        if (size > 0 && (unsigned long)size <= most && (b = malloc((size_t)size + 1)) && fread(b, 1, (size_t)size, f) == (size_t)size) { *n = (size_t)size; b[size] = 0; }
        else { free(b); b = NULL; }
    }
    return b;
}
static uint8_t *file_of(const char *folder, const char *name, size_t most, size_t *n)
{
    char p[PATH];
    FILE *f = in_folder(folder, name, p) ? opened(p) : NULL;
    uint8_t *b = all_of(f, most, n);
    if (f) fclose(f);
    return b;
}

/* ---- the signature ---- */

static bool sha256(const uint8_t *b, size_t n, uint8_t out[32])
{
#ifdef _WIN32
    BCRYPT_ALG_HANDLE alg;
    if (BCryptOpenAlgorithmProvider(&alg, BCRYPT_SHA256_ALGORITHM, NULL, 0)) return false;
    bool ok = !BCryptHash(alg, NULL, 0, (PUCHAR)b, (ULONG)n, out, 32);
    BCryptCloseAlgorithmProvider(alg, 0);
    return ok;
#else
    return CC_SHA256(b, (CC_LONG)n, out) != NULL;
#endif
}
/* This CMS signature is of these bytes, and by the certificate with this fingerprint. Who vouches for that isn't asked.
 * One that brings its own bytes is refused: macOS checks those and not ours, so any signature ETA ever made would do for anything. */
static bool cms_by(const uint8_t *cms, size_t n, const uint8_t *of, size_t len, const uint8_t want[32])
{
    uint8_t got[32];
    bool ok = false;
#ifdef _WIN32
    CRYPT_VERIFY_MESSAGE_PARA how = { .cbSize = sizeof how, .dwMsgAndCertEncodingType = X509_ASN_ENCODING | PKCS_7_ASN_ENCODING };
    const BYTE *parts[] = { of };
    DWORD lens[] = { (DWORD)len };
    PCCERT_CONTEXT cert = NULL;
    DWORD own = 1;
    HCRYPTMSG m = CryptMsgOpenToDecode(X509_ASN_ENCODING | PKCS_7_ASN_ENCODING, 0, 0, 0, NULL, NULL);
    bool bare = m && CryptMsgUpdate(m, cms, (DWORD)n, TRUE) && (!CryptMsgGetParam(m, CMSG_CONTENT_PARAM, 0, NULL, &own) || !own);
    if (m) CryptMsgClose(m);
    if (bare && CryptVerifyDetachedMessageSignature(&how, 0, cms, (DWORD)n, 1, parts, lens, &cert) && cert) ok = sha256(cert->pbCertEncoded, cert->cbCertEncoded, got) && !memcmp(got, want, 32);
    if (cert) CertFreeCertificateContext(cert);
#else
    CMSDecoderRef d = NULL;
    CFDataRef what = CFDataCreate(NULL, of, (CFIndex)len), der = NULL, own = NULL;
    SecPolicyRef any = SecPolicyCreateBasicX509();
    SecCertificateRef cert = NULL;
    size_t signers = 0;
    CMSSignerStatus is = kCMSSignerInvalidSignature;
    if (what && any && !CMSDecoderCreate(&d) && !CMSDecoderUpdateMessage(d, cms, n) && !CMSDecoderSetDetachedContent(d, what) && !CMSDecoderFinalizeMessage(d) &&
        !CMSDecoderCopyContent(d, &own) && !own &&
        !CMSDecoderGetNumSigners(d, &signers) && signers == 1 && !CMSDecoderCopySignerStatus(d, 0, any, false, &is, NULL, NULL) && is == kCMSSignerValid &&
        !CMSDecoderCopySignerCert(d, 0, &cert) && cert && (der = SecCertificateCopyData(cert)))
        ok = sha256(CFDataGetBytePtr(der), (size_t)CFDataGetLength(der), got) && !memcmp(got, want, 32);
    if (der) CFRelease(der);
    if (own) CFRelease(own);
    if (cert) CFRelease(cert);
    if (d) CFRelease(d);
    if (any) CFRelease(any);
    if (what) CFRelease(what);
#endif
    return ok;
}
static uint32_t u32(const uint8_t *b) { return (uint32_t)b[0] << 24 | (uint32_t)b[1] << 16 | (uint32_t)b[2] << 8 | b[3]; }
/* The blob at `at` in codesign's signature, with its own length. NULL: it isn't one, or doesn't fit. */
static const uint8_t *blob(const uint8_t *sig, size_t n, uint32_t at, uint32_t magic, uint32_t *len)
{
    if (at > n || n - at < 8 || u32(sig + at) != magic) return NULL;
    *len = u32(sig + at + 4);
    return *len >= 8 && *len <= n - at ? sig + at : NULL;
}
static bool signed_by(const uint8_t *sums, size_t size, const uint8_t *sig, size_t n, const uint8_t want[32])
{
    uint32_t ncd = 0, ncms = 0;
    const uint8_t *cd = NULL, *cms = NULL;
    if (n < 12 || u32(sig) != 0xfade0cc0) return false;
    uint32_t count = u32(sig + 8);
    if (count > 16 || 12 + 8 * (size_t)count > n) return false;
    for (uint32_t i = 0; i < count; i++) {
        uint32_t type = u32(sig + 12 + 8 * i), at = u32(sig + 16 + 8 * i);
        if (type == 0) cd = blob(sig, n, at, 0xfade0c02, &ncd);
        if (type == 0x10000) cms = blob(sig, n, at, 0xfade0b01, &ncms);
    }
    if (!cd || !cms || ncd < 44 || !cms_by(cms + 8, ncms - 8, cd, ncd, want)) return false;
    /* now what the CodeDirectory says is ETA's: the hash of each page of the file, and its size */
    uint64_t at = u32(cd + 16), slots = u32(cd + 28), page = cd[39] ? cd[39] < 32 ? 1ull << cd[39] : 0 : size;
    if (cd[36] != 32 || cd[37] != 2 || u32(cd + 32) != size || !size || !page || slots != (size + page - 1) / page || at + 32 * slots > ncd) return false;
    for (uint64_t i = 0; i < slots; i++) {
        uint8_t h[32];
        size_t from = (size_t)(i * page), k = size - from < page ? size - from : (size_t)page;
        if (!sha256(sums + from, k, h) || memcmp(h, cd + at + 32 * i, 32)) return false;
    }
    return true;
}
/* SHA256SUMS ("<sum>  <name>" on each line) has this file with this sum. */
static bool listed(const char *sums, const char *name, const uint8_t sum[32])
{
    char want[65 + 2 + 40];
    for (int i = 0; i < 32; i++) snprintf(want + 2 * i, 3, "%02x", sum[i]);
    snprintf(want + 64, sizeof want - 64, "  %s", name);
    for (const char *l = sums; *l; l += strcspn(l, "\n"), l += *l == '\n') {
        size_t n = strcspn(l, "\r\n");
        if (n == strlen(want) && !memcmp(l, want, n)) return true;
    }
    return false;
}
/* open: the library, still open, so that on Windows it stays the one that was checked until it is loaded. To close. */
static const char *checked(const char *folder, const addon_signer *by, FILE **open)
{
    char p[PATH];
    size_t n = 0, m = 0, k = 0;
    uint8_t sum[32], *sums = file_of(folder, FILES[0], 1 << 16, &n), *sig = file_of(folder, FILES[1], 1 << 20, &m), *lib = NULL;
    const char *bad = NULL;
    *open = in_folder(folder, BAE_ADDON_LIB, p) ? opened(p) : NULL;
    if (!by) by = &ADDON_ETA;
    if (!sums || !sig || !*open || !(lib = all_of(*open, BAE_ADDON_MOST, &k))) bad = MISSING;
    else if (!signed_by(sums, n, sig, m, by->sha256)) bad = NOT_ETA;
    else if (!sha256(lib, k, sum) || !listed((char *)sums, BAE_ADDON_LIB, sum)) bad = DAMAGED;
#ifndef _WIN32
    if (!bad && by->codesign) {   /* macOS asks for a signature in the library itself, and ETA's is there */
        CFURLRef url = CFURLCreateFromFileSystemRepresentation(NULL, (const UInt8 *)p, (CFIndex)strlen(p), false);
        CFStringRef words = CFStringCreateWithCString(NULL, by->codesign, kCFStringEncodingUTF8);
        SecStaticCodeRef code = NULL;
        SecRequirementRef rule = NULL;
        if (!url || !words || SecStaticCodeCreateWithPath(url, kSecCSDefaultFlags, &code) || SecRequirementCreateWithString(words, kSecCSDefaultFlags, &rule) ||
            SecStaticCodeCheckValidity(code, kSecCSCheckAllArchitectures | kSecCSStrictValidate, rule)) bad = NOT_ETA;
        if (rule) CFRelease(rule);
        if (code) CFRelease(code);
        if (words) CFRelease(words);
        if (url) CFRelease(url);
    }
#endif
    free(sums); free(sig); free(lib);
    return bad;
}
static void restore(const char *folder);
const char *addon_bad(const char *folder, const addon_signer *by)
{
    FILE *f;
    restore(folder);
    const char *bad = checked(folder, by, &f);
    if (f) fclose(f);
    return bad;
}

/* ---- into its folder ---- */

#ifdef _WIN32
static bool moved(const char *from, const char *to) { wchar_t a[LONG_PATH], b[LONG_PATH]; return MoveFileExW(wide(from, a, LONG_PATH), wide(to, b, LONG_PATH), MOVEFILE_WRITE_THROUGH); }
static bool there(const char *path) { wchar_t w[LONG_PATH]; return GetFileAttributesW(wide(path, w, LONG_PATH)) != INVALID_FILE_ATTRIBUTES; }
static void gone(const char *path, bool folder) { wchar_t w[LONG_PATH]; wide(path, w, LONG_PATH); if (folder) RemoveDirectoryW(w); else DeleteFileW(w); }
#else
static bool there(const char *path) { return !access(path, F_OK); }
static void gone(const char *path, bool folder) { if (folder) rmdir(path); else unlink(path); }
#endif
void addon_drop(const char *folder)
{
    char p[PATH];
    for (size_t i = 0; i < sizeof FILES / sizeof *FILES; i++) if (in_folder(folder, FILES[i], p)) gone(p, false);
    gone(folder, true);
}
/* Windows can't swap two folders: if it was cut off between the two moves, the add-on that was there is beside its place. */
static void restore(const char *folder)
{
#ifdef _WIN32
    char old[PATH];
    if (in_folder(folder, "", old) && snprintf(old, sizeof old, "%s.old", folder) < PATH && there(old)) { if (there(folder)) addon_drop(old); else moved(old, folder); }
#else
    (void)folder;
#endif
}
const char *addon_install(const char *downloaded, const char *folder, const addon_signer *by)
{
    const char *bad = addon_bad(downloaded, by);
    bool ok;
    if (bad) { addon_drop(downloaded); return bad; }
#ifdef _WIN32
    char old[PATH];
    snprintf(old, sizeof old, "%s.old", folder);
    restore(folder);
    bool had = there(folder);
    if (had && !moved(folder, old)) { addon_drop(downloaded); return "The BAE add-on is in use. Turn BAE off, then try again."; }
    ok = moved(downloaded, folder);
    if (had) { if (ok) addon_drop(old); else moved(old, folder); }
#else
    bool had = there(folder);
    ok = !(had ? renamex_np(downloaded, folder, RENAME_SWAP) : rename(downloaded, folder));
#endif
    addon_drop(downloaded);   /* now the old one, or what couldn't be moved */
    return ok ? NULL : "The BAE add-on couldn't be saved on this computer.";
}

/* ---- into this process ---- */

static void unload(bae_tone *t)
{
    if (t->ir) t->lib.ir_free(t->ir);
    t->ir = NULL; t->ir_path[0] = 0;
    if (!t->lib.file) return;
#ifdef _WIN32
    FreeLibrary(t->lib.file);
#else
    dlclose(t->lib.file);
#endif
    memset(&t->lib, 0, sizeof t->lib);
}
/* What is wrong, or NULL. */
static const char *load(bae_tone *t, const char *folder, const addon_signer *by)
{
    static const char *const NAMES[] = { "bae_addon_api", "bae_dsp_new_ir", "bae_dsp_tail", "bae_dsp_process", "bae_dsp_free", "bae_ir_parse", "bae_ir_info", "bae_ir_free", "bae_preset_parse", "bae_preset_format" };
    void **const to[] = { (void **)&t->lib.api, (void **)&t->lib.dsp_new, (void **)&t->lib.dsp_tail, (void **)&t->lib.dsp_process, (void **)&t->lib.dsp_free, (void **)&t->lib.ir_parse, (void **)&t->lib.ir_info, (void **)&t->lib.ir_free,
                          (void **)&t->lib.preset_parse, (void **)&t->lib.preset_format };
    _Static_assert(sizeof to / sizeof *to == sizeof NAMES / sizeof *NAMES && sizeof t->lib == sizeof(void *) * (1 + sizeof NAMES / sizeof *NAMES), "a name for each function");
    char p[PATH];
    FILE *f = NULL;
    if (t->lib.file) return NULL;
    restore(folder);
    const char *bad = checked(folder, by, &f);
    if (!bad) {
        in_folder(folder, BAE_ADDON_LIB, p);
#ifdef _WIN32
        wchar_t w[LONG_PATH];
        wide(p, w, LONG_PATH);
        for (wchar_t *c = w; *c; c++) if (*c == L'/') *c = L'\\';
        t->lib.file = LoadLibraryExW(w, NULL, LOAD_LIBRARY_SEARCH_SYSTEM32);
        for (size_t i = 0; t->lib.file && i < sizeof NAMES / sizeof *NAMES; i++) { FARPROC a = GetProcAddress(t->lib.file, NAMES[i]); memcpy(to[i], &a, sizeof a); }
#else
        /* ponytail: between the check and this a program of the same user could change the file; one that can do that can change this process too */
        t->lib.file = dlopen(p, RTLD_NOW | RTLD_LOCAL);
        for (size_t i = 0; t->lib.file && i < sizeof NAMES / sizeof *NAMES; i++) *to[i] = dlsym(t->lib.file, NAMES[i]);
#endif
        if (!t->lib.file) bad = "The BAE add-on couldn't be started on this computer.";
        for (size_t i = 0; !bad && i < sizeof NAMES / sizeof *NAMES; i++) if (!*to[i]) bad = "The BAE add-on needs another version of ETA Player. Update ETA.";
        if (!bad && t->lib.api() != BAE_ADDON_API) bad = "The BAE add-on needs another version of ETA Player. Update ETA.";
        if (bad) unload(t);
    }
    if (f) fclose(f);
    return bad;
}

/* ---- the commands ---- */

static bool from_hex(const char *h, bae_settings *s)
{
    uint8_t b[sizeof *s];
    if (strspn(h, "0123456789abcdef") != 2 * sizeof b || h[2 * sizeof b]) return false;
    for (size_t i = 0; i < sizeof b; i++) { unsigned v; sscanf(h + 2 * i, "%2x", &v); b[i] = (uint8_t)v; }
    memcpy(s, b, sizeof b);
    return true;
}
static void to_hex(const bae_settings *s, char out[2 * sizeof *s + 1]) { for (size_t i = 0; i < sizeof *s; i++) snprintf(out + 2 * i, 3, "%02x", ((const uint8_t *)s)[i]); }
/* {"ok":...} with one more thing in it; `says` as it can stand in JSON. */
static void reply(char *out, size_t cap, bool ok, const char *key, const char *says)
{
    size_t n = (size_t)snprintf(out, cap, "{\"ok\":%s,\"%s\":\"", ok ? "true" : "false", key);
    for (; *says && n + 4 < cap; says++) out[n++] = *says == '"' ? '\'' : *says == '\\' ? '/' : (unsigned char)*says < 32 ? ' ' : *says;
    snprintf(out + n, cap - n, "\"}");
}
/* The response for Convolution: a WAV file, or none. NULL: it is there, else why not, and then there is none. */
static const char *response(bae_tone *t, const char *path)
{
    static char why[200];
    if (!strcmp(path, t->ir_path)) return NULL;
    if (t->ir) t->lib.ir_free(t->ir);   /* builds have copies */
    t->ir = NULL; t->ir_path[0] = 0;
    if (path[0]) {
        FILE *f = strlen(path) < sizeof t->ir_path ? opened(path) : NULL;
        size_t n;
        uint8_t *b = all_of(f, BAE_IR_MAX_BYTES, &n);
        if (f) fclose(f);
        snprintf(why, sizeof why, "The impulse response can't be read, or is larger than 16 MB.");
        if (b) t->ir = t->lib.ir_parse(b, n, why, sizeof why);
        free(b);
        if (!t->ir) return why;
    }
    snprintf(t->ir_path, sizeof t->ir_path, "%s", path);
    return NULL;
}
void bae_command(bae_tone *t, char *line, char *out, size_t cap, const addon_signer *by)
{
    char *f[4] = { line };
    int n = 1;
    for (char *c = line; *c; c++) if (*c == '\t' && n < 4) { *c = 0; f[n++] = c + 1; }
    const char *bad = NULL;
    bae_settings s;
    char text[1200] = "";
    if (!strcmp(f[0], "off")) { bae_set(t, NULL); reply(out, cap, true, "bae", "off"); }
    else if (n < 3) reply(out, cap, false, "error", "bae: off, on, preset or link");
    else if ((bad = load(t, f[1], by))) { bae_set(t, NULL); reply(out, cap, false, "error", bad); }
    else if (!strcmp(f[0], "on")) {   /* on, the add-on's folder, the settings, the response's path or nothing */
        const char *no_ir = response(t, n > 3 ? f[3] : "");
        if (t->ir) t->lib.ir_info(t->ir, text, sizeof text);
        if (!from_hex(f[2], &s) || !bae_set(t, &s)) reply(out, cap, false, "error", "These settings don't fit the BAE add-on.");
        else if (no_ir) reply(out, cap, true, "no_response", no_ir);
        else reply(out, cap, true, "response", text);
    } else if (!strcmp(f[0], "preset")) {   /* preset, the folder, a link: the settings in it */
        int r = t->lib.preset_parse(f[2], &s, text, sizeof text);
        if (r < 0) reply(out, cap, false, "error", text);
        else { char hex[2 * sizeof s + 1]; bae_own(&s); to_hex(&s, hex); reply(out, cap, true, "settings", hex); }
    } else if (!strcmp(f[0], "link")) {   /* link, the folder, settings: a link with them */
        bool ok = from_hex(f[2], &s);
        if (ok) bae_own(&s);
        ok = ok && t->lib.preset_format(&s, text, sizeof text) >= 0;
        reply(out, cap, ok, ok ? "link" : "error", ok ? text : "These settings don't fit the BAE add-on.");
    } else reply(out, cap, false, "error", "bae: off, on, preset or link");
    if (bae_tidy(t)) unload(t);
}
const char *bae_now(bae_tone *t)
{
    if (bae_tidy(t)) unload(t);
    return t->on ? "on" : t->failed ? "failed" : "off";
}
