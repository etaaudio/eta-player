/* The BAE add-on of ETA's players: which one, whether it is from ETA, putting it in its folder, loading it, and the `play bae ...` commands. Both players use it.
 * SPDX-License-Identifier: MIT */
#ifndef ADDON_H
#define ADDON_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* The release that the players download, and the only place that says which. 0.x are prereleases, so GitHub's "latest" doesn't lead there. */
#define BAE_ADDON_VERSION "0.1.0"
#define BAE_ADDON_REPO "etaaudio/eta-addons"   /* the public repository of signed add-on binaries; its releases are <addon>-v<version> */
#define BAE_ADDON_TAG "bae-core-v"
#ifdef _WIN32
#define BAE_ADDON_LIB "bae_ffi.dll"
#else
#define BAE_ADDON_LIB "libbae_ffi.dylib"
#endif
#define BAE_ADDON_MOST (32u << 20)   /* bytes of any of its files */

/* ETA's certificate: its SHA-256 fingerprint. On a Mac also what codesign asks of the library itself. */
typedef struct { uint8_t sha256[32]; const char *codesign; } addon_signer;
extern const addon_signer ADDON_ETA;

/* What is wrong with the add-on in this folder (a path in UTF-8), or NULL: SHA256SUMS.sig is this signer's, it is for this SHA256SUMS, and that has this library. by NULL: ETA. */
const char *addon_bad(const char *folder, const addon_signer *by);
/* Downloaded files in place of the add-on, all at once. What is wrong, or NULL. If anything is, the one that was there stays, and the downloaded ones are gone. */
const char *addon_install(const char *downloaded, const char *folder, const addon_signer *by);
void addon_drop(const char *folder);   /* its files and the folder; nothing else that is in it */
#endif
