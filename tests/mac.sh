#!/bin/sh
# ETA Player's Mac check: its tests, and that the whole app compiles. ETA builds and tests the installer.
# Also run on the owner's Mac by ETA's packaging/mac-updates.sh. Needs flac. SPDX-License-Identifier: MIT
set -eux
cd "$(dirname "$0")/.."
sh packaging/passed.sh eta-sender || sh eta-sender/tests/mac.sh
sh tests/install_parts_test.sh
sh tests/wma.sh
make -C mac test-app
sh tests/eta_filter.sh
make -C mac check
