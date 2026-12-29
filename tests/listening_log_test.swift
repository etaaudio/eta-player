// SPDX-License-Identifier: MIT
// The listening log: what counts as a play, today's time, Pause, Clear and the file. Run by mac/App/build.mk (test-app), after ETAPlayer.swift's model.

@main struct ListeningLogTest {
    @MainActor static func main() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eta-listening-\(getpid())"), file = dir.appendingPathComponent("new/listening.jsonl")
        let name = "eta-listening-test-\(getpid())", settings = UserDefaults(suiteName: name)!
        defer { try? FileManager.default.removeItem(at: dir); settings.removePersistentDomain(forName: name); UserDefaults.standard.removeObject(forKey: "lastPlayed") }
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { exit(1) } }
        func opened() -> ListeningLog { ListeningLog(file, settings: settings) }
        func song(_ title: String, artist: String = "Artist", album: String = "Album", file: String? = nil) -> Track {
            var t = Track(url: URL(fileURLWithPath: file ?? "/Demo Music/\(title).flac"), title: title, artist: artist, format: "FLAC 16/44.1")
            t.album = album
            return t
        }
        let noon = Calendar.current.startOfDay(for: .now) + 12 * 3600
        var clock = noon
        /// Plays a song from one second to another, with a status every second.
        func play(_ l: ListeningLog, _ title: String, _ from: Int, _ to: Int, of long: Double = 200) { for s in from ... to { l.hear(song(title), at: Double(s), of: long, time: clock); clock += 1 } }
        func stats(_ l: ListeningLog, _ title: String, on day: Date? = nil) -> [Double]? { l.stats(for: song(title), on: day ?? noon).map { [Double($0.plays), $0.today] } }

        var l = opened()
        check(!l.paused && stats(l, "A") == nil, "it is on by default, and empty it has no stats")
        play(l, "A", 0, 29); check(stats(l, "A") == nil, "29 seconds are no play")
        play(l, "A", 30, 40); check(stats(l, "A") == [1, 40], "the song that plays counts after 30")
        l.hear(nil); clock += 600; play(l, "A", 40, 50); check(stats(l, "A") == [1, 50], "a pause is no listening, and no new play")
        play(l, "A", 150, 160); check(stats(l, "A") == [1, 60], "nor is a jump")
        l.hear(nil); clock += 600; play(l, "A", 180, 190); check(stats(l, "A") == [1, 70], "nor a jump during a pause")
        play(l, "A", 0, 40); check(stats(l, "A") == [2, 110], "from the start again it is a second play")
        play(l, "B", 0, 5); play(l, "C", 0, 10, of: 20); check(stats(l, "B") == [0, 120] && stats(l, "C") == [1, 120], "a skipped song is no play, half of a short one is")
        check(l.stats(for: nil, on: noon) == .init(plays: 0, today: 120), "today's time without a song")
        l.hear(nil)
        check(stats(opened(), "A") == [2, 120] && opened().plays.map(\.seconds) == [70, 40, 10], "the same after a restart")
        check(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600, "only this user can read the file")

        play(l, "D", 0, 40); l.pause(true)
        check(stats(l, "A") == nil && opened().paused && stats(opened(), "A") == nil, "paused, it has no stats, also after a restart")
        play(l, "D", 41, 80); play(l, "E", 0, 40); l.pause(false)
        check(stats(l, "D") == [1, 160] && stats(l, "E") == [0, 160], "what was played meanwhile isn't recorded, and what was there is kept")
        play(l, "D", 81, 91); check(stats(l, "D") == [1, 170], "the song goes on, without the time in between")

        let week = noon + 7 * 86400
        l.pause(true); clock = week; l.pause(false)
        play(l, "D", 0, 40); check(stats(l, "D", on: week) == [2, 40], "the same song a week later is another play")
        l.hear(nil); clock += 86400; play(l, "D", 41, 81); check(stats(l, "D", on: week + 86400) == [3, 40], "also if it goes on in the middle")
        check(stats(l, "D") == [3, 170], "and that day's time stays")
        l.hear(nil)

        let f = try FileHandle(forWritingTo: file); f.seekToEndOfFile(); f.write(Data("\n{\"key\":\"cut o".utf8)); try f.close()
        l = opened(); play(l, "F", 0, 40); l.hear(nil); check(opened().plays.map(\.title) == ["A", "A", "C", "D", "D", "D", "F"], "a line that was cut off spoils no other")

        play(l, "F", 41, 45); check(l.clear() && l.stats(for: song("F")) == nil && !FileManager.default.fileExists(atPath: file.path) && opened().plays.isEmpty, "cleared, it has no stats and no file")
        check(l.clear(), "clearing an empty log is no error")
        play(l, "F", 46, 50); check(l.stats(for: song("F")) == nil, "the song that was cleared doesn't come back")
        clock = noon; play(l, "G", 0, 40); check(stats(l, "G") == [1, 40], "and it goes on recording")

        check(l.stats(for: song("g", artist: "ARTIST", file: "/Demo Music/copy.m4a"), on: noon)?.plays == 1, "another file with the same tags is the same song")
        check(l.stats(for: song("G", album: "Live"), on: noon)?.plays == 0, "on another album it isn't")
        for s in 0 ... 30 { l.hear(song("01", artist: "", album: "", file: "/Demo Music/a/01.flac"), at: Double(s), time: clock); clock += 1 }
        check(["a", "b"].map { l.stats(for: song("01", artist: "", album: "", file: "/Demo Music/\($0)/01.flac"), on: noon)?.plays } == [1, 0], "without tags a song is its file")

        // What the player says goes into the log.
        let p = Player()
        p.ask = { _ in ["ok": true] }; p.send = { _, _ in ["ok": true] }
        check(l.clear(), "cleared for the player"); l.follow(p)
        func say(_ state: String, _ at: Double) async throws {
            p.queue = [song("H")]
            p.status = ["player": ["state": state, "index": 1, "position_s": at, "duration_s": 2.0] as [String: Any]]
            try await Task.sleep(for: .milliseconds(20))
        }
        try await say("paused", 0); try await say("paused", 1.5); check(l.plays.isEmpty, "a paused song isn't heard")
        try await say("playing", 0); try await say("playing", 1.5); check(l.plays.map(\.title) == ["H"] && l.plays[0].seconds == 1.5, "a playing one is")
        p.queue = [Track(Station(name: "Radio", url: "http://localhost/radio"))]
        try await Task.sleep(for: .milliseconds(20))
        for at in [0, 1.5] { p.status = ["player": ["state": "playing", "index": 1, "position_s": at, "duration_s": 2.0] as [String: Any]]; try await Task.sleep(for: .milliseconds(20)) }
        check(l.plays.map(\.title) == ["H"], "radio isn't")
    }
}
