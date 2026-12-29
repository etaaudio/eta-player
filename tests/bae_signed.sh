#!/bin/sh
# The BAE add-on's signature, as ETA Player checks it, on a Mac and on Windows (MSYS2): with a throwaway certificate in place of ETA's, and codesign's format made here, as codesign needs a keychain.
# Needs openssl. With a folder that has the real add-on, signed by ETA:  sh tests/bae_signed.sh <folder>   SPDX-License-Identifier: MIT
set -eu
cd "$(dirname "$0")/.."
T=$(mktemp -d "${TMPDIR:-/tmp}/bae-signed.XXXXXX"); trap 'rm -rf "$T"' EXIT
case $(uname) in Darwin) LIB=libbae_ffi.dylib LIBS="-framework Security -framework CoreFoundation" ;; *) LIB=bae_ffi.dll LIBS="-lbcrypt -lcrypt32 -static" ;; esac
# shellcheck disable=SC2086
${CC:-cc} -std=gnu11 -Wall -Wextra -Werror -D_WIN32_WINNT=0x0A00 tests/bae_signed_test.c -o "$T/test" $LIBS
[ $# = 0 ] || real=$(cd "$1" && pwd)
root=$PWD; cd "$T"
sum() { openssl dgst -sha256 "$@" | sed 's/.* //'; }
for who in us them; do
    MSYS2_ARG_CONV_EXCL='*' openssl req -x509 -newkey rsa:2048 -nodes -days 2 -subj "/CN=$who" -keyout $who.key -out $who.crt 2>/dev/null
done
fp=$(openssl x509 -in us.crt -outform DER | sum)
# signed <folder> <who> <page, log2; 0: one>: SHA256SUMS and SHA256SUMS.sig for what is in it
signed() {
    { echo "$(sum < "$1/$LIB")  $LIB"; echo "$(echo x | sum)  bae_ffi.h"; } > "$1/SHA256SUMS"
    if [ "$3" = 0 ]; then h=$(sum < "$1/SHA256SUMS"); else
        h='' i=0 size=$(wc -c < "$1/SHA256SUMS") page=$((1 << $3))
        while [ $((i * page)) -lt "$size" ]; do h=$h$(dd if="$1/SHA256SUMS" bs=$page skip=$i count=1 2>/dev/null | sum); i=$((i + 1)); done
    fi
    ./test cd "$1/SHA256SUMS" "$h" "$3" cd
    openssl cms -sign -binary -in cd -signer "$2.crt" -inkey "$2.key" -outform DER -md sha256 -out cms
    ./test wrap cd cms "$1/SHA256SUMS.sig"
}
make() { rm -rf "$1"; mkdir "$1"; echo "$2" > "$1/$LIB"; echo "$2" > "$1/version"; signed "$1" "${3:-us}" "${4:-0}"; }
ok() { ./test "$@" || { echo "FAIL: refused: $*"; exit 1; }; }
no() { if says=$(./test "$@"); then echo "FAIL: not refused: $*"; exit 1; fi; [ -n "$says" ] || { echo "FAIL: it didn't say why: $*"; exit 1; }; }

# made by codesign with the certificate ETA had before "ETA Audio 2026"
ok codesign "$root/tests/bae_codesign.sig" e963c697cdc2f5fc7cc678c0d5f52775c009fa3f52971ed5b0e4659d1893ecef
echo "ok   bae: a signature that codesign made is read, and ETA's former certificate is refused"
make a one; ok check a "$fp"
make a one us 6; ok check a "$fp"   # pages of 64 bytes
no check a eta
make a one them; no check a "$fp"
make a one; echo more >> a/SHA256SUMS; no check a "$fp"
make a one; echo more >> a/$LIB; no check a "$fp"
make a one; echo two > a/$LIB; echo "$(sum < a/$LIB)  $LIB" > a/SHA256SUMS; no check a "$fp"   # a new sum for another library
make a one; rm a/SHA256SUMS.sig; no check a "$fp"
make a one; make b two; cp b/SHA256SUMS.sig a/; no check a "$fp"   # another release's signature
make a one; cp cd signed; echo two > a/$LIB; signed a them 0   # the right certificate's signature, with what it signed inside, for another SHA256SUMS
openssl cms -sign -binary -nodetach -in signed -signer us.crt -inkey us.key -outform DER -md sha256 -out cms; ./test wrap cd cms a/SHA256SUMS.sig; no check a "$fp"
make a one; openssl cms -sign -binary -in us.crt -signer us.crt -inkey us.key -outform DER -out cms; ./test wrap cd cms a/SHA256SUMS.sig; no check a "$fp"   # a signature of something else
for n in 0 4 11 27 40 100 700; do make a one; dd if=a/SHA256SUMS.sig of=cut bs=1 count=$n 2>/dev/null; cp cut a/SHA256SUMS.sig; no check a "$fp"; done
echo "ok   bae: only what the right certificate signed is taken"

make new one; ok install new "$fp" here; [ "$(cat here/$LIB)" = one ] && [ ! -e new ]
make new two; ok install new "$fp" here; [ "$(cat here/$LIB)" = two ] && [ "$(cat here/version)" = two ] && [ ! -e new ]
make new bad them; no install new "$fp" here; [ "$(cat here/$LIB)" = two ] && [ ! -e new ]; ok check here "$fp"
make new three; echo x >> new/$LIB; no install new "$fp" here; [ "$(cat here/$LIB)" = two ] && [ ! -e new ]; ok check here "$fp"
if [ $LIB = bae_ffi.dll ]; then mv here here.old; ok check here "$fp"; [ ! -e here.old ]; fi   # it was cut off between the two moves
echo "ok   bae: a new one takes its place whole, and one that isn't right changes nothing"

if [ -n "${BAE_LIB:-}" ]; then   # a library of bae-core's, signed by nobody
    mkdir lib; cp "$BAE_LIB" lib/$LIB; signed lib us 0
    { printf 'RIFF\044\004\0\0WAVEfmt \020\0\0\0\001\0\001\0\200\273\0\0\0\167\001\0\002\0\020\0data\0\004\0\0\377\177'; head -c 1022 /dev/zero; } > ir.wav
    ok load lib "$fp" ir.wav
    echo "ok   bae: bae-core's library, loaded, heard and unloaded"
fi
if [ -n "${real:-}" ]; then ok check "$real" eta; echo "ok   bae: ETA's own signature"; fi
cd "$root"
