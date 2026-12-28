#!/bin/sh
# Our WMA decoder makes the same sound on every computer, to the last bit: run on Linux, on Windows and by mac.sh. SPDX-License-Identifier: MIT
set -e
cd "$(dirname "$0")/.."
OUT=${TMPDIR:-/tmp}/eta-player-tests; mkdir -p "$OUT"
echo "== WMA"
MF=; case $(uname -s) in MINGW*|MSYS*|UCRT*) MF="-static -lmfplat -lmfreadwrite -lmfuuid -lole32 -luuid" ;; esac
for o in "-O2" "-O0 $WMA_SAN"; do
    ${CC:-cc} -std=c11 -Wall -Wextra -Werror $o wma/check.c wma/Wma.c -o "$OUT/wma_check" -lm $MF
    "$OUT/wma_check" 92e6aeb0ec617b6f=tests/wma/v1-noise.wma 320b6a1d11737f3d=tests/wma/v1-stereo.wma e670f692b8ae04c3=tests/wma/v2-noise.wma 16e9cc7a94bce18e=tests/wma/v2-short-blocks.wma 3732309c351ec718=tests/wma/v2-short-noise.wma 8abee699667b5fa3=tests/wma/v2-stereo.wma a6519d4a40cc0703=tests/tagged.wma
done
# damaged files: refused or played as far as they go, never a crash
for f in tests/wma/*.wma; do for n in 0 29 200 700 1500 2400; do head -c $n "$f" > "$OUT/cut.wma"; "$OUT/wma_check" "$OUT/cut.wma" >/dev/null || [ $? = 1 ]; done; done
echo "ok   cut files"
