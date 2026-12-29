/* Add-ons of ETA's players: whether the one in a folder is from ETA. SHA256SUMS.sig is what codesign --detached made of SHA256SUMS: a CodeDirectory with the SHA-256 of
 * every page of SHA256SUMS, and a CMS signature of that CodeDirectory. ETA's certificate is self-signed, so it is known by its fingerprint. The system's own cryptography
 * does the work: Security on a Mac, crypt32 on Windows. The same check as the BAE add-on's (bae/addon.c), for any add-on: its library's name is passed in.
 * Both players use it. SPDX-License-Identifier: MIT */
#ifndef ADDON_CHECK_H
#define ADDON_CHECK_H
#if defined _WIN32 || defined __APPLE__   /* the players' systems. Elsewhere only their tests are built, without add-ons */
#define ADDON_MOST (32u << 20)   /* bytes of any of its files */
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include "../windows/util.h"
#include <windows.h>
#include <wincrypt.h>
#include <bcrypt.h>
#include <io.h>
#include <fcntl.h>
#else
#include <CommonCrypto/CommonDigest.h>
#include <Security/Security.h>
#endif

/* One of ETA's certificates: its SHA-256 fingerprint. On a Mac also what codesign asks of the library itself: the same certificate, as codesign's language has only its SHA-1.
 * also: another certificate that is taken too, or NULL. */
typedef struct addon_signer { uint8_t sha256[32]; const char *codesign; const struct addon_signer *also; } addon_signer;
/* Everything is signed with the new one. The old one only keeps add-ons working that people have already, and goes on 31 March 2027, as in mac/App/MetaEngine.swift. */
static const addon_signer ADDON_ETA_OLD = { { 0xE9, 0x63, 0xC6, 0x97, 0xCD, 0xC2, 0xF5, 0xFC, 0x7C, 0xC6, 0x78, 0xC0, 0xD5, 0xF5, 0x27, 0x75, 0xC0, 0x09, 0xFA, 0x3F, 0x52, 0x97, 0x1E, 0xD5, 0xB0, 0xE4, 0x65, 0x9D, 0x18, 0x93, 0xEC, 0xEF },
                                 "certificate leaf = H\"2aad830c710154a9e1be31294442915d6d60380d\"", NULL };   /* ETA Audio, until 31 March 2027 */
static const addon_signer ADDON_ETA = { { 0x3B, 0xF3, 0x12, 0x67, 0x79, 0x69, 0xD1, 0x55, 0x2D, 0xE0, 0x1A, 0x63, 0x41, 0xFF, 0xDB, 0xEB, 0x2A, 0xC8, 0x9A, 0x68, 0x21, 0x45, 0x1B, 0xF5, 0x67, 0x0A, 0xA0, 0xBE, 0xD0, 0x1B, 0xC8, 0xEB },
                                 "certificate leaf = H\"48a4735c8131177a6f307f8d9c975eee827bbfd6\"", &ADDON_ETA_OLD };   /* ETA Audio 2026, packaging/check-certificate.sh */

static const char NOT_ETA[] = "This add-on isn't signed by ETA.", DAMAGED[] = "This add-on is damaged.", MISSING[] = "This add-on isn't complete.";
static const char *const FILES[] = { "SHA256SUMS", "SHA256SUMS.sig" };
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
/* Which of these signers signed it, or NULL. */
static const addon_signer *signer_of(const addon_signer *by, const uint8_t *sums, size_t size, const uint8_t *sig, size_t n)
{
    while (by && !signed_by(sums, size, sig, n, by->sha256)) by = by->also;
    return by;
}
/* What is wrong with the add-on in this folder, or NULL: SHA256SUMS.sig is this signer's, it is for this SHA256SUMS, and that has the library lib. by NULL: ETA, with either of its certificates.
 * open: the library, still open, so that on Windows it stays the one that was checked until it is loaded. To close. */
static inline const char *addon_check(const char *folder, const char *lib, const addon_signer *by, FILE **open)
{
    char p[PATH];
    size_t n = 0, m = 0, k = 0;
    uint8_t sum[32], *sums = file_of(folder, FILES[0], 1 << 16, &n), *sig = file_of(folder, FILES[1], 1 << 20, &m), *data = NULL;
    const char *bad = NULL;
    *open = in_folder(folder, lib, p) ? opened(p) : NULL;
    if (!by) by = &ADDON_ETA;
    if (!sums || !sig || !*open || !(data = all_of(*open, ADDON_MOST, &k))) bad = MISSING;
    else if (!(by = signer_of(by, sums, n, sig, m))) bad = NOT_ETA;
    else if (!sha256(data, k, sum) || !listed((char *)sums, lib, sum)) bad = DAMAGED;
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
    free(sums); free(sig); free(data);
    return bad;
}
#endif
#endif
