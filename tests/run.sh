#!/bin/sh
# The Windows player's tests that need no Windows: play modes, tags, library, search and update check. The Mac's are in
# mac.sh. On a Raspberry Pi 4 (39-bit address space) AddressSanitizer can't start: run with SAN=undefined. SPDX-License-Identifier: MIT
set -e
cd "$(dirname "$0")/.."
OUT=${TMPDIR:-/tmp}/eta-player-tests; mkdir -p "$OUT"
C="${CC:-cc} -Wall -Wextra -Werror -fsanitize=${SAN:-address,undefined} -fno-sanitize-recover=all -g"
$C -std=c11 tests/test_modes.c -o "$OUT/test_modes" -lm
echo "== modes"; "$OUT/test_modes"
$C -std=gnu11 -D_GNU_SOURCE -D_Nullable= -D_Nonnull= -Ieta-library tests/test_library.c windows/tags.c windows/library.c eta-library/LibraryCore.c -o "$OUT/test_library" -lm
echo "== library"; "$OUT/test_library"
