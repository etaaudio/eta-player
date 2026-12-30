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
quit() { osascript -e 'tell application "ETA Player" to quit'; for n in 1 2 3 4 5 6 7 8; do pgrep -x "ETA Player" >/dev/null || break; sleep 1; done; pkill -9 -x "ETA Player" && echo "had to be ended"; sleep 1; }
defaults write com.etaaudio.player ApplePersistenceIgnoreState -bool true
start() { defaults delete com.etaaudio.player lastPlayed 2>/dev/null; defaults write com.etaaudio.player showsLibrary -bool false; open --stdout "$O/app.txt" --stderr "$O/app.txt" "$A"; sleep 7; lsappinfo list | grep -A3 "ETA Player" | head -4; pgrep -lx "ETA Player" || echo "NOT RUNNING"; }
look() { sample "ETA Player" 2 -file "$O/sample-$1.txt" >/dev/null 2>&1; screencapture -x "$O/screen-$1.png"; }
# An empty library
rm -f "$LIB"; start; drive light size:1240x800 "press:Mix" shot:empty; quit
# A library, nothing played yet, without the add-on
cp "$W/library.json" "$LIB"; start; drive size:1240x800 "press:Mix" shot:first-start "press:Click to choose what comes next" shot:rings-in-bar key:53 "press:Shuffle library" shot:shuffled "double:Refresh Mix" wait:1 shot:refreshed; quit
defaults read $D etaMood; defaults delete $D etaMood
seed() { defaults write $D etaList -data "$(python3 scratch/seed.py "$L" "$LOG" "$W/songs.json" "$@")"; }
echo "09 Glass Meridian.flac" > "$W/plays"
# A log that is nearly empty
seed few; start; drive size:1240x800 "press:Mix" wait:2 shot:few; quit
# In the middle of an evening
seed; start; look evening; drive size:1240x800 "press:Mix" wait:2 shot:light tree size:1000x500 shot:smallest "press:Shows the receiver" wait:1 shot:smallest-receiver key:53 "press:Close" wait:1 size:1240x800 wait:1 dark shot:dark-receiver; quit; start; drive size:1240x800 "press:Mix" wait:1 shot:dark light; true "press:Shows the receiver" wait:1 shot:dark-receiver "press:Close" wait:1 light
defaults write $D listeningLogPaused -bool true; quit; start; look paused; drive "press:Mix" wait:2 shot:paused; quit
# Does the library's cover row alone end it on this machine? Without a list, a log and Mix
defaults delete $D etaList; defaults delete $D lastPlayed; defaults delete $D listeningLogPaused; rm -f "$LOG"; : > "$W/plays"; defaults write $D showsLibrary -bool true
( "$A/Contents/MacOS/ETA Player" > "$O/library-alone.txt" 2>&1; echo "ended with $?" >> "$O/library-alone.txt" ) & sleep 15; screencapture -x "$O/screen-library.png"; pkill -9 -x "ETA Player"; sleep 1
cp "$HOME/Library/Logs/DiagnosticReports/"*.ips "$O/" 2>/dev/null; true
