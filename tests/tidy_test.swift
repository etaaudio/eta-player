// SPDX-License-Identifier: MIT
// What Tidy Up Library tells the library, and Stop during an undo, with a script in ETA Meta's place. Run by mac/App/build.mk (test-app), after Tidy.swift's first part.

// Stand-ins for the two pages and the covers
@MainActor final class ArtPicker { var online = true, changed: ([String]) -> Void = { _ in }; init(_ exe: URL) {}; func start(_ folder: String) {}; func close() {} }
typealias ReleaseDates = ArtPicker
@MainActor enum Cover { static var forgotten = 0; static func forget() { forgotten += 1 } }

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

        let f = tidy(.fix)
        f.start(); try await wait("two albums lack tags") { f.state == .review && f.ticked.count == 1 }
        f.doIt(); try await wait("one is written") { f.state == .idle }
        check(told.last == [root + "/One"] && told.count == 2, "its songs are read again: a folder's date needn't change when a song is written to")

        let u = tidy(nil)
        u.undo(); try await wait("files go back") { u.count == "1 of 5 files moved" }
        u.stop(); check(u.stopping, "Stop"); try await wait("the undo stops") { u.state == .idle }
        check(told.last == [root] && told.count == 3, "the library learns of the files that are back already")
        check(u.head == "Stopped" && u.count == "Some files may not be back yet. To go on, press Undo Last Move" && !u.stopping, "and so does the user: \(u.head), \(u.count)")
        u.undo(); try await wait("again") { u.count == "1 of 5 files moved" }
        u.close(); check(u.state == .idle && told.count == 4, "also when the window is closed meanwhile")
        FileManager.default.createFile(atPath: dir.appendingPathComponent("whole").path, contents: nil)
        u.undo(); try await wait("a whole undo") { u.state == .idle }
        check(u.head == "Undone" && u.count == "5 files moved back" && told.count == 5, "says so: \(u.head), \(u.count)")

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
