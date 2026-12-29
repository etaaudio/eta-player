#!/bin/bash
set -ux
X=$(ls -d /Applications/Xcode_26*.app 2>/dev/null | sort -V | tail -1); [ -z "$X" ] || export DEVELOPER_DIR="$X/Contents/Developer"; swiftc --version
W=$RUNNER_TEMP/eta; O=$PWD/scratch/results; rm -rf "$O"; mkdir -p "$W" "$O"
L="$HOME/Music/ETA"; mkdir -p "$L"; cp scratch/music/*.flac "$L/"
make -C mac build/eta-player VERSION=2.6.0 > "$O/build.txt" 2>&1 || { tail -40 "$O/build.txt"; exit 1; }
grep -i "warning" "$O/build.txt"; rm "$O/build.txt"
A="$W/ETA Player.app"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp mac/App/Info.plist "$A/Contents/"; cp mac/App/ETAPlayer.icns mac/App/Assets.car "$A/Contents/Resources/"; cp mac/build/eta-player "$A/Contents/MacOS/ETA Player"
codesign -s - -f "$A"
P=(); while read -r f; do P+=("$L/$f"); done < scratch/music/order.txt
defaults write com.etaaudio.player playlist -array "${P[@]}"
echo '{}' > "$W/state.json"; : > "$W/log.txt"; chmod 666 "$W/state.json" "$W/log.txt"
sudo python3 scratch/fake_etad.py "$W/state.json" "$W/log.txt" & sleep 2
swiftc -O scratch/drive.swift -o "$W/drive" || exit 1
open "$A"; sleep 12
mkdir -p "$O/shots"; "$W/drive" "$O/shots" "$W/state.json" "$W/log.txt" "$A" 2>&1 | tee "$O/log.txt"
rm -f "$O"/desk-*.png
