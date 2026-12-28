#!/bin/sh
# Runs a build, and fails if a compiler or a tool of Apple's had something to say:  sh tests/quiet.sh <command...>
# SPDX-License-Identifier: MIT
set -u
o=$(mktemp) || exit 1
trap 'rm -f "$o"' EXIT
"$@" > "$o" 2>&1; r=$?
cat "$o"
[ $r = 0 ] || exit $r
! grep -n -e 'warning:' -e 'replacing existing signature' "$o" > /dev/null || { echo "FAIL: the build works, but with warnings:"; grep -e 'warning:' -e 'replacing existing signature' "$o"; exit 1; }
