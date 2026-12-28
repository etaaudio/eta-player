// SPDX-License-Identifier: MIT
import AppKit
// What Tidy Up Library tells the library, and Stop during an undo, with a script in ETA Meta's place. Run by mac/App/build.mk (test-app), after Tidy.swift's first part.

// Stand-ins for the two pages and the covers
@MainActor final class ArtPicker { var online = true, changed: ([String]) -> Void = { _ in }; init(_ exe: URL) {}; func start(_ folder: String) {}; func close() {} }
typealias ReleaseDates = ArtPicker
@MainActor enum Cover { static var forgotten = 0; static func forget() { forgotten += 1 }; nonisolated static let names = ["cover.jpg", "cover.png"]; nonisolated static func of(_ u: URL) async -> NSImage? { nil }; nonisolated static func small(_ s: CGImageSource?, _ most: Int) -> NSImage? { s.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }.map { NSImage(cgImage: $0, size: .zero) } } }

@main struct TidyTest {
    @MainActor static func main() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eta-tidy-\(getpid())"), exe = dir.appendingPathComponent("eta-meta")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("music"), withIntermediateDirectories: true)
        let suite = "eta-tidy-test", settings = UserDefaults(suiteName: suite)!
        settings.removePersistentDomain(forName: suite)
        defer { try? FileManager.default.removeItem(at: dir); settings.removePersistentDomain(forName: suite) }
        let root = realpath(dir.appendingPathComponent("music").path, nil).map { r in defer { free(r) }; return String(cString: r) } ?? ""
        try #"""
        #!/bin/sh
        printf 'eta-meta\t1\n'
        while IFS= read -r l; do
            case "$l" in
            open*) printf 'done\topen\n';;
            sort) printf 'done\tsort\n';;
            matches) cat 'ROOT/../places'; printf 'done\tmatches\n';;
            match?*) echo "$l" >> 'ROOT/../matched'; case "$l" in match*Mixes*) k=2;; match*away*) k=0;; match*pic.jpg*) k=3;; match*c.flac*) k=4;; *) k=1;; esac
                [ $k = 0 ] || printf 'place\t%s\tsong\t1\t%s\tROOT/One/x\n' $k "$(printf %s "$l" | cut -f2)" >> 'ROOT/../places'; printf 'done\tmatch\n';;
            move*) echo "$l" >> 'ROOT/../moved'; printf 'moved\t1\ndone\tmove\n';;
            pictures) printf 'done\tpictures\n';;
            leftovers) printf 'done\tleftovers\n';;
            covers) printf 'album\t1\topen\t\tArtist\tOne\tROOT/One\nalbum\t2\topen\t\tArtist\tTwo\tROOT/Two\ndone\tcovers\n';;
            search*) printf 'found\t1\tx\t4\nabcd\nfound\t2\tx\t4\nabcd\ndone\tsearch\n';;
            save*1) printf 'saved\t1\tROOT/One\ndone\tsave\n';;
            save*2) printf 'saved\t2\tROOT/Two\ndone\tsave\n';;
            tags) printf 'fix\t1\t2\t9\t\tArtist\tOne\tROOT/One\nfix\t2\t1\t9\tyears\tArtist\tTwo\tROOT/Two\ndone\ttags\n';;
            write*) printf 'wrote\t2\ndone\twrite\n';;
            undo*) if [ -e 'ROOT/../whole' ]; then printf 'undone\t5\ndone\tundo\n'; else printf 'at\tmoved\t1\t5\n'; fi;;
            stop) printf 'failed\tundo\tstopped\n';;
            key*) sleep 0.4; printf 'failed\tkey\tno-key\n';;
            try*right) printf 'done\ttry\n';;
            try*wrong) printf 'failed\ttry\tkey-refused\n';;
            try*) exit;;
            esac
        done
        """#.replacingOccurrences(of: "ROOT", with: root).write(to: exe, atomically: true, encoding: .utf8)
        chmod(exe.path, 0o755)

        func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { exit(1) } }
        func wait(_ what: String, _ done: () -> Bool) async throws {
            for _ in 0..<100 where !done() { try await Task.sleep(nanoseconds: 50_000_000) }
            check(done(), what)
        }
        var told: [[String]] = []
        func tidy(_ step: Tidy.Step?) -> Tidy {
            let t = Tidy(exe, settings: settings, dates: true, online: true)
            for s in Tidy.Step.allCases where t.on[s.rawValue] != (s == step) { t.flip(s) }
            t.folder = root; t.written = { told.append($0.sorted()) }
            return t
        }

        let c = tidy(.covers)
        c.start(); try await wait("two covers are found") { c.state == .review && c.items.count == 2 }
        c.tick(2); c.doIt(); try await wait("one is saved") { c.state == .idle }
        check(c.results[Tidy.Step.covers.rawValue] == "1 saved" && told == [[root + "/One"]] && Cover.forgotten == 1, "the library looks at that album again, and the player at its covers: \(told)")
        c.start(); try await wait("once more") { c.state == .review }
        c.stop(); check(c.head == "Stopped" && told.count == 1, "nothing was changed: nothing is told")

        // A cover that is only inside the songs: shown with the others, and saved beside them, but the library's covers stay as they are.
        func made(_ name: String, in at: String) throws -> CoverCopy {
            let d = URL(fileURLWithPath: at).appendingPathComponent(name), song = d.appendingPathComponent("1.dsf"); try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
            let g = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!, png = NSMutableData()
            let w = CGImageDestinationCreateWithData(png, "public.png" as CFString, 1, nil)!; CGImageDestinationAddImage(w, g.makeImage()!, nil); CGImageDestinationFinalize(w)
            let art = Array("\0image/png\0\u{3}\0".utf8) + [UInt8](png as Data), n = art.count + 10
            var b = Array("DSD ".utf8) + [UInt8](repeating: 0, count: 16) + [80, 0, 0, 0, 0, 0, 0, 0] + Array("fmt ".utf8)
            b += [52, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0, 0, 0x11, 0x2b, 0, 1] + [UInt8](repeating: 0, count: 19)
            b += Array("ID3".utf8) + [3, 0, 0] + [21, 14, 7, 0].map { UInt8(n >> $0 & 127) }
            b += Array("APIC".utf8) + [24, 16, 8, 0].map { UInt8(art.count >> $0 & 255) } + [0, 0] + art
            try Data(b).write(to: song)
            return CoverCopy(folder: d.path, title: name, artist: "Artist", song: song, cover: song)
        }
        func there(_ c: CoverCopy) -> Bool { FileManager.default.fileExists(atPath: c.folder + "/cover.png") }
        let three = try made("Three", in: root), four = try made("Four", in: root), other = try made("Other", in: root + "-other"); defer { try? FileManager.default.removeItem(atPath: root + "-other") }
        let i = tidy(.covers); i.albums = { [three, four, other] }; i.match = { $0 == root ? 7 : 0 }
        i.start(); try await wait("two more are inside songs, one is in another folder") { i.state == .review && i.items.count == 4 && i.matched == 7 }
        check(!there(three) && !there(four), "nothing is written before a yes")
        for x in i.items where x.head != "Three" { i.tick(x.id) }
        i.doIt(); try await wait("one is saved beside its songs") { i.state == .idle }
        check(there(three) && !there(four) && !there(other) && i.results[Tidy.Step.covers.rawValue] == "1 saved" && told.count == 1 && Cover.forgotten == 1, "only the one with a tick, and no song is read again")
        chmod(four.folder, 0o555); i.start(); try await wait("the rest") { i.state == .review && i.items.count == 3 }
        for x in i.items where x.head != "Four" { i.tick(x.id) }
        i.doIt(); try await wait("a locked folder") { i.state == .idle }
        chmod(four.folder, 0o755); check(!there(four) && i.note.hasPrefix("1 cover couldn't be saved"), "says so: \(i.note)")

        // What was matched by cover: the sure ones have a tick, but no part of a mix; what ETA Meta leaves out isn't shown
        check(tidy(.sort).lists == ["sort", "pictures", "leftovers"], "an older ETA Meta gets no matches")
        try (String(contentsOf: exe, encoding: .utf8) + "\n#\0matches\0").write(to: exe, atomically: true, encoding: .utf8); chmod(exe.path, 0o755)
        let s = tidy(.sort), was = told.count
        func m(_ f: String, _ how: CoverMatch.How, _ sure: Bool) -> CoverMatch { CoverMatch(file: root + "/" + f, song: how == .look, folder: root + "/One", artist: "Artist", title: "One", how: how, far: 0.5, sure: sure) }
        let copy = CoverMatch(file: root + "/Unsorted/c.flac", song: true, folder: root + "/One", artist: "Artist", title: "One", how: .title, far: 1, sure: true, have: "FLAC")
        s.pairs = { $0 == root ? [m("Unsorted/a.flac", .look, true), m("Unsorted/Mixes/b.flac", .look, true), m("away.flac", .look, true), m("pic.jpg", .name, false), copy] : [] }
        s.start(); try await wait("four are shown") { s.state == .review && s.items.count == 4 }
        check(!s.items[3].on && !s.items[3].doubt && s.items[3].sub == "One, Artist has this song already, as FLAC: this is one more copy. Moves to One/x", "a song the album has: certain, but no tick: \(s.items[3].sub)")
        check(s.list == "matches" && s.ticked.map(\.head) == ["Unsorted/a.flac"] && s.items[0].sub == "One, Artist has this cover. Moves to One/x", "the sure one: \(s.items.map(\.sub))")
        check(s.items[1].sub.contains("part of a mix") && s.items[2].sub.contains("best guess") && !FileManager.default.fileExists(atPath: root + "/../moved"), "the others say why, and nothing has moved")
        s.doIt(); try await wait("it moves") { s.state == .idle }
        check((try? String(contentsOfFile: root + "/../moved", encoding: .utf8)) == "move\tmatches\t1\n" && s.results[Tidy.Step.sort.rawValue] == "1 moved" && told.count == was + 1, "only that, and the library looks again")

        let f = tidy(.fix)
        f.start(); try await wait("two albums lack tags") { f.state == .review && f.ticked.count == 1 }
        f.doIt(); try await wait("one is written") { f.state == .idle }
        check(told.last == [root + "/One"] && told.count == 3, "its songs are read again: a folder's date needn't change when a song is written to")

        let u = tidy(nil)
        u.undo(); try await wait("files go back") { u.count == "1 of 5 files moved" }
        u.stop(); check(u.stopping, "Stop"); try await wait("the undo stops") { u.state == .idle }
        check(told.last == [root] && told.count == 4, "the library learns of the files that are back already")
        check(u.head == "Stopped" && u.count == "Some files may not be back yet. To go on, press Undo Last Move" && !u.stopping, "and so does the user: \(u.head), \(u.count)")
        u.undo(); try await wait("again") { u.count == "1 of 5 files moved" }
        u.close(); check(u.state == .idle && told.count == 5, "also when the window is closed meanwhile")
        FileManager.default.createFile(atPath: dir.appendingPathComponent("whole").path, contents: nil)
        u.undo(); try await wait("a whole undo") { u.state == .idle }
        check(u.head == "Undone" && u.count == "5 files moved back" && told.count == 6, "says so: \(u.head), \(u.count)")

        // The Discogs key stays in its field until ETA Meta has answered.
        let k = tidy(nil)
        func save(_ s: String) async throws { k.typed = s; k.saveKey(); try await wait("an answer") { k.key != .asking } }
        k.openKey(); k.typed = "right"; k.saveKey(); check(k.key == .asking && k.typed == "right", "Save while it still looks for the old key: the new one stays")
        try await wait("there was no old one") { k.key == .none }; check(k.typed == "right", "and is still there then")
        try await save("ends"); check(k.key == .failed && k.typed == "ends", "ETA Meta ended: Save can be pressed again")
        try await save("wrong"); check(k.key == .refused && k.typed.isEmpty, "refused: the field is free for another one")
        try await save(" right\n"); check(k.key == .good && k.typed.isEmpty, "saved: it leaves the field")
        k.typed = "right"; k.closeKey(); check(k.typed.isEmpty, "Back takes it out, too")
    }
}
