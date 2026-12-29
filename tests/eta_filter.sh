#!/bin/sh
# The ETA Filter add-on through the player's own loader and converter, on a Mac and on Windows (MSYS2): which one is loaded and which isn't, with a stand-in for the filter
# and a throwaway certificate in place of ETA's. On a Mac, after `make -C mac test-app`, also the output's test with it. Needs openssl.
# With a real add-on:  sh tests/eta_filter.sh <folder> [the SHA-256 of the certificate that signed it, hex; else ETA's]   SPDX-License-Identifier: MIT
set -eu
cd "$(dirname "$0")/.."
T=$(mktemp -d "${TMPDIR:-/tmp}/eta-filter.XXXXXX"); trap 'rm -rf "$T"' EXIT
case $(uname) in Darwin) LIB=libeta_filter.dylib LIBS="-framework Security -framework CoreFoundation" ;; *) LIB=eta_filter.dll LIBS="-lbcrypt -lcrypt32 -static" ;; esac
C="${CC:-cc} -std=gnu11 -O1 -Wall -Wextra -Werror -D_WIN32_WINNT=0x0A00"; P=eta-sender/eta-protocol/common
# shellcheck disable=SC2086
$C -I$P tests/test_convert.c $P/eta_format.c $P/eta_proto.c -o "$T/convert" -lm $LIBS
heard() {   # heard <folder> [fingerprint]
    export ETA_FILTER_TEST_ADDON="$1"; if [ -n "${2:-}" ]; then export ETA_FILTER_TEST_SIGNER="$2"; fi
    "$T/convert"
    if [ -x mac/build/mac_output_test ]; then (cd mac && build/mac_output_test); fi
    unset ETA_FILTER_TEST_ADDON ETA_FILTER_TEST_SIGNER
}
if [ $# != 0 ]; then heard "$(cd "$1" && pwd)" "${2:-}"; echo "ok   ETA Filter: this add-on is loaded"; exit; fi

# .dll on a Mac too: without an ending, Windows would make them .exe
$C -DSIGN tests/eta_filter_standin.c -o "$T/sign"
$C -shared tests/eta_filter_standin.c -o "$T/lib.dll"
$C -shared -DAPI=99 tests/eta_filter_standin.c -o "$T/newer.dll"
sum() { openssl dgst -sha256 "$@" | sed 's/.* //'; }
for who in us them other; do MSYS2_ARG_CONV_EXCL='*' openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=$who" -keyout "$T/$who.key" -out "$T/$who.crt" 2>/dev/null; done
fp=$(openssl x509 -in "$T/us.crt" -outform DER | sum)
them=$(openssl x509 -in "$T/them.crt" -outform DER | sum)
cms() { who=$1; shift; openssl cms -sign -binary "$@" -signer "$T/$who.crt" -inkey "$T/$who.key" -outform DER -md sha256 -out "$T/cms"; }
make() {   # make <who signs it> <library>
    rm -rf "$T/a"; mkdir "$T/a"; cp "$2" "$T/a/$LIB"
    echo "$(sum < "$T/a/$LIB")  $LIB" > "$T/a/SHA256SUMS"
    "$T/sign" cd "$T/a/SHA256SUMS" "$(sum < "$T/a/SHA256SUMS")" "$T/cd"
    cms "$1" -in "$T/cd"; "$T/sign" wrap "$T/cd" "$T/cms" "$T/a/SHA256SUMS.sig"
}
no() {   # no <what the loader says>
    if ! ETA_FILTER_TEST_ADDON="$T/a" ETA_FILTER_TEST_BAD="$1" ETA_FILTER_TEST_SIGNER="$fp" "$T/convert" > "$T/said" 2>&1; then cat "$T/said"; echo "FAIL: not refused, or not as: $1"; exit 1; fi
}
make us "$T/lib.dll"; heard "$T/a" "$fp"
echo "ok   ETA Filter: an add-on that the right certificate signed is loaded and heard"
if ETA_FILTER_TEST_ADDON="$T/a" ETA_FILTER_TEST_SIGNER="$them,$fp" "$T/convert" > "$T/said" 2>&1; then :; else cat "$T/said"; echo "FAIL: the second of two certificates wasn't taken"; exit 1; fi
make other "$T/lib.dll"; one=$fp; fp="$them,$one"; no "signed by ETA"; fp=$one
echo "ok   ETA Filter: either of two certificates is taken, and a third isn't"
make us "$T/lib.dll"; rm "$T/a/$LIB"; no complete
make us "$T/lib.dll"; rm "$T/a/SHA256SUMS.sig"; no complete
make them "$T/lib.dll"; no "signed by ETA"
make us "$T/lib.dll"; echo more >> "$T/a/$LIB"; no damaged
make us "$T/lib.dll"; cp "$T/newer.dll" "$T/a/$LIB"; echo "$(sum < "$T/a/$LIB")  $LIB" > "$T/a/SHA256SUMS"; no "signed by ETA"   # a new sum for another library
make us "$T/lib.dll"; cp "$T/cd" "$T/signed"; make them "$T/newer.dll"   # the right certificate's signature, with what it signed inside, for another library
cms us -nodetach -in "$T/signed"; "$T/sign" wrap "$T/cd" "$T/cms" "$T/a/SHA256SUMS.sig"; no "signed by ETA"
make us "$T/newer.dll"; no "another version"
make us "$T/lib.dll"; if ETA_FILTER_TEST_ADDON="$T/a" ETA_FILTER_TEST_BAD="signed by ETA" "$T/convert" > "$T/said" 2>&1; then :; else cat "$T/said"; echo "FAIL: a certificate that isn't ETA's was taken"; exit 1; fi
echo "ok   ETA Filter: none is loaded that isn't whole, isn't signed by the right certificate, or is for another version"
