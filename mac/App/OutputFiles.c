/* eta-send's player (player.c) with the Mac's decoder: Apple's own, as etad has it, so that ALAC, AAC and MP3 play here too.
 * build.mk gives player.c these names in place of eta_dec_*. SPDX-License-Identifier: MIT */
#include "etad.h"
#include "eta_decode.h"

extern _Atomic bool out_exact;   /* the song that plays is bit-perfect */

eta_dec *out_dec_open(uint8_t *ram, size_t size, eta_phys *phys, uint32_t *rate, uint64_t *frames, const char **err);
void out_dec_set_dop(eta_dec *d);
uint32_t out_dec_read(eta_dec *d, uint8_t *out, uint32_t frames);
int out_dec_seek(eta_dec *d, uint64_t frame);
void out_dec_close(eta_dec *d);

eta_dec *out_dec_open(uint8_t *ram, size_t size, eta_phys *phys, uint32_t *rate, uint64_t *frames, const char **err)
{
    uint32_t p = 0;
    dec *d = dec_open_mem(ram, size, &p, rate, frames, err);
    _Static_assert((int)ETA_SHM_PHYS_S24_3 == (int)ETA_PHYS_S24_3 && (int)ETA_SHM_PHYS_S32 == (int)ETA_PHYS_S32 && (int)ETA_SHM_PHYS_DSD32 == (int)ETA_PHYS_DSD32, "the same numbers");
    if (d) *phys = (eta_phys)p;
    return (eta_dec *)d;
}
void out_dec_set_dop(eta_dec *d) { dec_set_dop((dec *)d); }
uint32_t out_dec_read(eta_dec *d, uint8_t *out, uint32_t frames) { out_exact = dec_exact((dec *)d); return dec_read((dec *)d, out, frames); }
int out_dec_seek(eta_dec *d, uint64_t frame) { return dec_seek((dec *)d, frame); }
void out_dec_close(eta_dec *d) { dec_close((dec *)d); }
