/* BAE in the process that plays (mac/App/Output.c, windows/output.c). Both are for one thread at a time, as all of tone.h but bae_run. SPDX-License-Identifier: MIT */
#ifndef COMMAND_H
#define COMMAND_H
#include "addon.h"
#include "tone.h"
/* After "play bae ": off; or, with tabs between, on <folder> <settings> <response>, preset <folder> <link>, link <folder> <settings>. Settings are bae_settings in hexadecimal.
 * The library is loaded for them, once it is known to be ETA's, and unloaded when BAE is off and nothing of it sounds any more. by NULL: ETA. */
void bae_command(bae_tone *t, char *line, char *out, size_t cap, const addon_signer *by);
/* "on", "off", or "failed": it gave something that is no sound and was turned off. About once a second: it also frees what isn't used any more. */
const char *bae_now(bae_tone *t);
#endif
