#!/bin/sh
# The Windows player's tests that need no Windows: play modes, the formats of this PC's outputs and the converter for them, tags, library, search and update check. The Mac's are in
# mac.sh; its installer's needs no Mac either. On a Raspberry Pi 4 (39-bit address space) AddressSanitizer can't start: run with SAN=undefined. SPDX-License-Identifier: MIT
set -e
cd "$(dirname "$0")/.."
OUT=${TMPDIR:-/tmp}/eta-player-tests; mkdir -p "$OUT"
C="${CC:-cc} -Wall -Wextra -Werror -fsanitize=${SAN:-address,undefined} -fno-sanitize-recover=all -g"
$C -std=c11 tests/test_modes.c -o "$OUT/test_modes" -lm
echo "== modes"; "$OUT/test_modes"
$C -std=c11 -Ieta-sender/eta-protocol/common tests/test_device.c eta-sender/eta-protocol/common/eta_format.c eta-sender/eta-protocol/common/eta_proto.c -o "$OUT/test_device"
echo "== device"; "$OUT/test_device"
$C -std=gnu11 -D_GNU_SOURCE -Ieta-library tests/test_library.c windows/library.c eta-library/LibraryCore.c -o "$OUT/test_library" -lm
$C -O1 -std=c11 -Ieta-sender/eta-protocol/common tests/test_convert.c eta-sender/eta-protocol/common/eta_format.c eta-sender/eta-protocol/common/eta_proto.c -o "$OUT/test_convert" -lm
echo "== convert"; "$OUT/test_convert"
echo "== library"; "$OUT/test_library"
echo "== the Mac's installer"; sh tests/install_parts_test.sh
