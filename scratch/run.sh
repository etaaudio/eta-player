#!/bin/bash
set -ux
W=$RUNNER_TEMP/eta; O=$PWD/scratch/results; rm -rf "$O"; mkdir -p "$W" "$O"
L="$HOME/Music/Made Up"; mkdir -p "$L"; cp scratch/music/* "$L/"
python3 scratch/library.py "$L" "$HOME/Library/Application Support/ETA Library/library.json"; rm "$L/songs.json"
make -C mac build/eta-player > "$O/build.txt" 2>&1 || { grep -E 'error|warning' "$O/build.txt"; exit 1; }
if grep -E "warning:" "$O/build.txt"; then echo "WARNINGS"; exit 1; fi
A="$W/ETA Player.app"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp mac/App/Info.plist "$A/Contents/"; cp mac/App/ETAPlayer.icns mac/App/Assets.car "$A/Contents/Resources/"; cp mac/build/eta-player "$A/Contents/MacOS/ETA Player"
codesign -s - -f "$A"
defaults write com.etaaudio.player playlist -array "$L/01 Lamp by the Stairs.flac" "$L/02 Window Facing East.flac" "$L/03 The Third Drawer.flac" "$L/04 A Door Left Ajar.flac"
sudo python3 scratch/fake_etad.py "$W/asked.txt" & sleep 2
swiftc -O scratch/drive.swift -o "$W/drive" || exit 1
open "$A"; sleep 10
"$W/drive" "$O" 2>&1 | tee "$O/log.txt"
cp "$W/asked.txt" "$O/" 2>/dev/null; cat "$HOME/Library/Application Support/ETA Player/listening.jsonl" > "$O/listening.txt" 2>&1
cp "$HOME/Library/Logs/DiagnosticReports/"*.ips "$O/" 2>/dev/null; true
