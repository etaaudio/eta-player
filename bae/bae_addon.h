// SPDX-License-Identifier: MPL-2.0
// The BAE add-on for ETA Player: bae_ffi.h's functions, plus this one. A player loads the library
// (libbae_ffi.dylib on macOS, bae_ffi.dll on Windows), calls bae_addon_api first, and unloads it
// when the number isn't one it knows. A new number means bae_ffi.h changed in a way an older player
// can't use; adding a function keeps the number.
//
// Crossfeed: ETA Player keeps its own, so it sets feed to BAE_FEED_OFF in every bae_settings it
// hands to bae_dsp_new, bae_dsp_new_ir and bae_dsp_set, also after bae_preset_parse and
// bae_saved_parse. Then nothing of one channel reaches the other through BAE's crossfeed.
#ifndef BAE_ADDON_H
#define BAE_ADDON_H

#include "bae_ffi.h"

#define BAE_ADDON_API 1

uint32_t bae_addon_api(void);   /* BAE_ADDON_API of the library that was loaded */

#endif
