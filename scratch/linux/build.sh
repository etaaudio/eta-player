#!/bin/sh
# Compiles the player's model and the radio on Linux, and runs the radio's part of tests/playlist_test.swift
set -e
H=/tmp/claude-0/s/667672913870/scratchpad/work/harness; R=/home/user/eta-player; SW=/tmp/claude-0/s/667672913870/scratchpad/swift/usr/bin/swiftc; O=$H/out
cd $H
[ -f $O/SwiftUI.swiftmodule ] || for m in AVFoundation Combine UniformTypeIdentifiers AudioToolbox SwiftUI; do $SW -swift-version 5 -parse-as-library -emit-module -emit-library -static -module-name $m stubs/$m.swift -o $O/lib$m.a -emit-module-path $O/$m.swiftmodule; done
{ echo 'import Foundation'; cat side.swift.body; } > $O/side.swift
sed '/^\/\/ MARK: - Views/,$d; s/Unmanaged<CFDictionary>/CFHold/g; s/fileURLWithPath: String(cString: p)/fileURLWithPath: String(cString: p)/' $R/mac/App/ETAPlayer.swift > $O/ETAPlayer.swift
(echo; sed '/^\/\/ MARK: - How it looks/,$d' $R/mac/App/MenuBar.swift | grep -v '^import') >> $O/ETAPlayer.swift
echo 'import Foundation
struct CFHold { func takeRetainedValue() -> Any { 0 } }' > $O/hold.swift
sed 's/Darwin\./Glibc./g; s/^import Foundation/import Foundation\nimport SwiftUI\nimport Glibc/' $R/mac/App/RadioPlay.swift > $O/RadioPlay.swift
sed '/^\/\/ MARK: - How it looks/,$d' $R/mac/App/RadioRings.swift > $O/RadioRings.swift
{ echo 'import Foundation
import SwiftUI
@main struct PlaylistTest { @MainActor static func main() async throws {
    setvbuf(stdout, nil, _IOLBF, 0)
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eta-rings-\(getpid())"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
    func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { exit(1) } }
    try await rings(dir, check); print("all") } }'; sed -n '/^\/\/ MARK: The radio from a song/,$p' $R/tests/playlist_test.swift; } > $O/test.swift
$SW -swift-version 5 -parse-as-library "$@" -I $O -L $O $O/ETAPlayer.swift $O/hold.swift $O/side.swift $O/RadioPlay.swift $O/RadioRings.swift $R/mac/App/RadioMix.swift $R/mac/App/SuggestAddon.swift shims.swift $O/test.swift -lSwiftUI -lAudioToolbox -lCombine -lAVFoundation -lUniformTypeIdentifiers -o $O/test
