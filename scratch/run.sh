#!/bin/bash
set -ux
W=$RUNNER_TEMP/eta; O=$PWD/scratch/results; rm -rf "$O"; mkdir -p "$W" "$O"
L="$HOME/Music/Made Up"; mkdir -p "$L"; cp scratch/music/*.flac "$L/"; cp scratch/music/songs.json "$W/songs.json"; cp "$W/songs.json" "$L/"
LIB="$HOME/Library/Application Support/ETA Library/library.json"; LOG="$HOME/Library/Application Support/ETA Player/listening.jsonl"
python3 scratch/library.py "$L" "$LIB"; rm "$L/songs.json"; cp "$LIB" "$W/library.json"
make -C mac build/eta-player > "$O/build.txt" 2>&1 || { grep -E 'error|warning' -A4 "$O/build.txt"; exit 1; }
grep -E "warning:" "$O/build.txt"
A="$W/ETA Player.app"; mkdir -p "$A/Contents/MacOS" "$A/Contents/Resources"
cp mac/App/Info.plist "$A/Contents/"; cp mac/App/ETAPlayer.icns mac/App/Assets.car "$A/Contents/Resources/"; cp mac/build/eta-player "$A/Contents/MacOS/ETA Player"
codesign -s - -f "$A"
: > "$W/plays"; sudo python3 scratch/fake_etad.py "$W/plays" & sleep 1
swiftc -O scratch/drive.swift -o "$W/drive" || exit 1
D=com.etaaudio.player; drive() { "$W/drive" "$O" "$@" 2>&1 | tee -a "$O/log.txt"; }
quit() { osascript -e 'tell application "ETA Player" to quit'; sleep 2; killall "ETA Player" 2>/dev/null; sleep 1; }
start() { open "$A"; sleep 7; }
# An empty library
rm -f "$LIB"; start; drive light size:1240x760 "press:For You" shot:empty tree; quit
# A library, nothing played yet, without the add-on
cp "$W/library.json" "$LIB"; start; drive size:1240x760 "press:For You" shot:first-start "press:What ETA plays next" shot:rings-in-bar key:53 "press:Shuffle library" shot:shuffled; quit
defaults read $D etaMood; defaults delete $D etaMood
# In the middle of an evening
defaults write $D etaList -data "$(python3 scratch/seed.py "$L" "$LOG" "$W/songs.json")"; echo "09 Glass Meridian.flac" > "$W/plays"
start; drive size:1240x760 "press:For You" wait:2 shot:light size:1000x700 shot:smallest "press:Shows the receiver" wait:1 shot:smallest-receiver tree size:1240x760 key:53 dark shot:dark-receiver "press:Close" wait:1 shot:dark light "press:Library" wait:1 shot:library
defaults write $D listeningLogPaused -bool true; quit; start; drive "press:For You" wait:2 shot:paused; quit
cp "$HOME/Library/Logs/DiagnosticReports/"*.ips "$O/" 2>/dev/null; true
