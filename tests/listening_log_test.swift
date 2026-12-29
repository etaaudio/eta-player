// mac/App/ListeningLog.swift: what counts as a play, today's time, Pause, Clear and the file. make -C mac test-app
// SPDX-License-Identifier: MIT

@main struct Test {
    @MainActor static func main() {
        var bad = 0
        func ck(_ what: String, _ ok: Bool) { if !ok { bad += 1; print("FAIL \(what)") } }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eta-listening-\(getpid())"), file = dir.appendingPathComponent("new/listening.jsonl")
        let name = "eta-listening-test-\(getpid())", settings = UserDefaults(suiteName: name)!
        defer { try? FileManager.default.removeItem(at: dir); settings.removePersistentDomain(forName: name) }
        func open() -> ListeningLog { ListeningLog(file, settings: settings) }
        var clock = Calendar.current.startOfDay(for: .now) + 12 * 3600   // noon, whenever this runs
        let noon = clock
        func song(_ title: String) -> Play { Play(key: title, title: title, artist: "Artist", album: "Album", start: clock, seconds: 0) }
        /// Plays a song from one second to another, with a status every second.
        func play(_ l: ListeningLog, _ title: String, _ from: Int, _ to: Int, of long: Double = 200) { for s in from ... to { l.hear(song(title), at: Double(s), of: long, time: clock); clock += 1 } }

        var l = open()
        ck("on by default, no stats yet", !l.paused && l.stats(forKey: "A", on: noon) == nil)
        play(l, "A", 0, 29); ck("29 seconds are no play", l.stats(forKey: "A", on: noon) == nil)
        play(l, "A", 30, 40); ck("the song that plays counts", l.stats(forKey: "A", on: noon) == ListeningStats(plays: 1, today: 40))
        l.hear(nil); clock += 600; play(l, "A", 40, 50); ck("a pause isn't listening, and is no new play", l.stats(forKey: "A", on: noon) == ListeningStats(plays: 1, today: 50))
        play(l, "A", 150, 160); ck("nor is a jump", l.stats(forKey: "A", on: noon) == ListeningStats(plays: 1, today: 60))
        play(l, "A", 0, 40); ck("from the start again: a second play", l.stats(forKey: "A", on: noon) == ListeningStats(plays: 2, today: 100))
        play(l, "B", 0, 5); play(l, "C", 0, 10, of: 20); ck("a skipped song is none, half of a short one is", l.plays.map(\.key) == ["A", "A", "C"])
        ck("another song", l.stats(forKey: "B", on: noon)?.plays == 0 && l.stats(forKey: nil, on: noon) == ListeningStats(plays: 0, today: 110))
        ck("the next day", l.stats(forKey: "A", on: noon + 86400) == ListeningStats(plays: 2, today: 0))
        l.hear(nil)
        ck("the same after a restart", open().stats(forKey: "A", on: noon) == ListeningStats(plays: 2, today: 110) && open().plays.map(\.seconds) == [60, 40, 10])
        ck("for this user only", (try? FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int) == 0o600)

        play(l, "D", 0, 40); l.pause(true)
        ck("paused: no stats, also after a restart", l.stats(forKey: "A", on: noon) == nil && open().paused && open().stats(forKey: "A", on: noon) == nil)
        play(l, "D", 41, 80); play(l, "E", 0, 40)
        l.pause(false); ck("nothing was recorded meanwhile, and nothing is lost", l.stats(forKey: "D", on: noon) == ListeningStats(plays: 1, today: 150) && l.stats(forKey: "E", on: noon)?.plays == 0)
        play(l, "E", 41, 51); ck("on again in the middle of a song", l.stats(forKey: "E", on: noon) == ListeningStats(plays: 0, today: 150))
        l.pause(true); play(l, "E", 52, 90); l.pause(false); play(l, "E", 91, 101); l.hear(nil)
        ck("the time in between isn't counted", l.stats(forKey: "E", on: noon)?.plays == 0)

        let f = try! FileHandle(forWritingTo: file); f.seekToEndOfFile(); f.write(Data("\n{\"key\":\"cut o".utf8)); try! f.close()
        l = open(); play(l, "F", 0, 40); l.hear(nil); ck("a line that was cut off spoils no other", open().plays.map(\.key) == ["A", "A", "C", "D", "F"])

        play(l, "F", 41, 45); ck("cleared", l.clear() && l.stats(forKey: "F", on: noon) == nil && !FileManager.default.fileExists(atPath: file.path) && open().plays.isEmpty)
        ck("cleared twice", l.clear())
        play(l, "F", 46, 50); ck("still none", l.stats(forKey: "F", on: noon) == nil)
        play(l, "G", 0, 40); ck("it goes on recording", l.stats(forKey: "G", on: noon) == ListeningStats(plays: 1, today: 40))

        let k = Play.key(title: "Song", artist: "Artist", album: "Album", path: "/a.flac")
        ck("the same song in another file", k == Play.key(title: "song", artist: "ARTIST", album: "Album", path: "/b.m4a") && k != Play.key(title: "Song", artist: "Artist", album: "Live", path: "/a.flac"))
        ck("without tags it is the file", Play.key(title: "01", artist: "", album: "", path: "/a/01.flac") != Play.key(title: "01", artist: "", album: "", path: "/b/01.flac"))
        print(bad == 0 ? "ok   listening log" : "\(bad) failed"); exit(bad == 0 ? 0 : 1)
    }
}
