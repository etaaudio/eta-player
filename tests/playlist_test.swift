// SPDX-License-Identifier: MIT
// The saved playlist shows as it is read, and a change made meanwhile loses nothing. Run by mac/App/build.mk (test-app), after ETAPlayer.swift's model.

func release(_ s: String) { let fd = open(s, O_RDWR | O_NONBLOCK); usleep(700_000); close(fd) }

@main struct PlaylistTest {
    @MainActor static func main() async throws {
        for k in ["lastPlayed", "lastPlace", "output", "outputName", "convert", "rates", "volume", "precise", "crossfeed x"] { UserDefaults.standard.removeObject(forKey: k) }   // left by a run that failed
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eta-playlist-\(getpid())")
        try FileManager.default.createDirectory(at: dir.appendingPathComponent("@eaDir"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir); for k in ["playlist", "lastPlayed", "lastPlace"] { UserDefaults.standard.removeObject(forKey: k) } }
        func file(_ name: String) -> String { let p = dir.appendingPathComponent(name).path; FileManager.default.createFile(atPath: p, contents: Data()); return p }
        func real(_ p: String) -> String { realpath(p, nil).map { r in defer { free(r) }; return String(cString: r) } ?? p }
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { exit(1) } }
        func wait(_ what: String, _ done: () -> Bool) async throws {
            for _ in 0..<100 where !done() { try await Task.sleep(nanoseconds: 100_000_000) }
            check(done(), what)
        }

        let a = file("a.wav"), junk = file("@eaDir/a.wav"), c = file("c.wav"), more = file("more.wav")
        let slow = (0..<3).map { dir.appendingPathComponent("slow\($0).wav").path }   // pipes: reading one waits, as on a slow NAS, until it is opened here
        for s in slow { mkfifo(s, 0o600) }

        UserDefaults.standard.set([a, junk, slow[0], slow[1], slow[2], c], forKey: "playlist")
        let p = Player()
        await Task.detached { release(slow[0]) }.value
        try await wait("songs show while others are still read") { !p.tracks.isEmpty && p.loading > 0 }
        check(p.tracks.first?.url.path == a, "the first song is first")
        p.add(urls: [URL(fileURLWithPath: more)])
        try await wait("a song can be added meanwhile") { p.tracks.contains { $0.url.path == more } }
        let kept = Set(UserDefaults.standard.stringArray(forKey: "playlist") ?? [])
        check(kept.isSuperset(of: [a, more, slow[1], slow[2], c]), "what is not read yet stays saved")
        await Task.detached { release(slow[1]); release(slow[2]) }.value
        try await wait("everything is read") { p.loading == 0 }
        check(p.tracks.count == 6 && !p.tracks.contains { $0.url.path == junk }, "all songs, without a Synology's own copies")
        p.save()
        check(UserDefaults.standard.stringArray(forKey: "playlist") == p.tracks.map(\.url.path), "saved as it shows")

        // A folder removed from the library, while one of its songs hangs.
        let nas = dir.appendingPathComponent("nas").path, near = file("nas.wav")
        try FileManager.default.createDirectory(atPath: nas, withIntermediateDirectories: true)
        let n1 = file("nas/1.wav"), n2 = file("nas/2.wav"), hung = nas + "/hung.wav", slow3 = dir.appendingPathComponent("slow3.wav").path
        for s in [hung, slow3] { mkfifo(s, 0o600) }
        UserDefaults.standard.set([a, n1, slow3, hung, n2, near, c], forKey: "playlist")
        let q = Player()
        await Task.detached { release(slow3) }.value
        try await wait("reads up to the song that hangs") { q.tracks.count == 3 && q.loading == 1 }
        q.remove(folder: nas)
        check(!q.tracks.contains { $0.url.path == n1 }, "its songs leave the playlist at once")
        try await wait("and the others are read, without waiting for it") { q.loading == 0 }
        check(q.tracks.map(\.url.path) == [a, slow3, near, c] && UserDefaults.standard.stringArray(forKey: "playlist") == [a, slow3, near, c], "only its songs are gone, for good")
        await Task.detached { release(hung) }.value; try await Task.sleep(nanoseconds: 300_000_000)
        check(q.tracks.count == 4 && q.loading == 0, "also when it answers after all")

        // Dropped on the playlist: every song joins it, in the order of the drop, and the folders with music go on to the library.
        let (d1, d2, none) = ("drop/b", "drop/a", "drop/none")
        for d in [d1 + "/2nd album", d2, none] { try FileManager.default.createDirectory(at: dir.appendingPathComponent(d), withIntermediateDirectories: true) }
        let songs = [file(d1 + "/1.wav"), file(d1 + "/2nd album/1.wav"), a, file(d2 + "/1.wav")].map(real), link = dir.appendingPathComponent("link")
        _ = file(none + "/notes.txt")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.appendingPathComponent(d2))
        UserDefaults.standard.set([c], forKey: "playlist")
        let s = Player()
        try await wait("a playlist with a song") { s.loading == 0 }
        var got: [[URL]] = [], before = 0
        s.add(dropped: [dir.appendingPathComponent(d1), URL(fileURLWithPath: a), dir.appendingPathComponent(none), link]) { got.append($0); before = s.tracks.count }
        try await wait("a drop is read") { s.loading == 0 }
        check(s.tracks.map { real($0.url.path) } == [real(c)] + songs, "all songs of all albums, in the order of the drop: \(s.tracks.map(\.url.path))")
        check(got.map { $0.map(\.path) } == [[d1, d2].map { real(dir.appendingPathComponent($0).path) }] && before == 5, "the library gets the folders with music by their real paths, after the songs: \(got)")
        check(s.message == nil && UserDefaults.standard.stringArray(forKey: "playlist") == s.tracks.map(\.url.path), "and it is saved")
        s.add(dropped: [dir.appendingPathComponent(none)]) { got.append($0) }
        try await wait("a folder without music says so") { s.loading == 0 && s.message == Player.noMusic }
        check(got.count == 1 && s.tracks.count == 5, "and joins nothing")

        // Two albums asked for quickly: the first one's file hangs, and must not start after the second.
        UserDefaults.standard.set([String](), forKey: "playlist")
        let r = Player(), late = file("late.wav")
        var two = [late, a].map { Track(URL(fileURLWithPath: $0)) }
        for i in two.indices { two[i].playable = true }
        unlink(late); mkfifo(late, 0o600)
        nonisolated(unsafe) var sent: [String] = []
        r.ask = { _ in ["ok": true] }   // never the service that runs here
        r.send = { files, start in sent.append(files[start].name); files.forEach { close($0.fd) }; return nil }
        try await wait("ready") { r.loading == 0 }
        r.tracks = two
        r.play(row: 0); r.playPause(selected: nil); r.play(row: 1)
        await Task.detached { release(late); release(late) }.value; try await Task.sleep(nanoseconds: 500_000_000)
        check(sent == ["a.wav"], "only the song asked for last starts: \(sent)")

        // The song that plays is known by what was sent, not by its place or its file's name.
        func plays(_ i: Int, _ track: String) { r.status = ["player": ["state": "playing", "index": i, "track": track]] }
        r.tracks = ["x/01.wav", "y/01.wav", "y/02.wav"].map { n in try? FileManager.default.createDirectory(at: dir.appendingPathComponent(n).deletingLastPathComponent(), withIntermediateDirectories: true); var t = Track(URL(fileURLWithPath: file(n))); t.playable = true; return t }
        let (x1, y1, y2) = (r.tracks[0], r.tracks[1], r.tracks[2])
        plays(1, "01.wav"); r.play(row: 1)
        check(r.playing?.id != y1.id, "a song that was asked for doesn't play yet")
        try await wait("it is sent") { sent.count == 2 }; try await Task.sleep(nanoseconds: 200_000_000)
        plays(2, "01.wav"); check(r.playing?.id == y1.id && r.currentRow == 1, "the song that plays")
        r.remove([x1.id]); check(r.playing?.id == y1.id && r.currentRow == 0, "also after another one is taken off the playlist")
        r.remove([y1.id]); check(r.playing?.id == y1.id && r.currentRow == nil, "and after it is taken off itself")
        r.status = [:]; r.tracks = [x1, y1]
        let fresh = Player(); fresh.tracks = [x1, y1, y2]
        fresh.status = ["player": ["state": "playing", "index": 1, "track": "01.wav"]]; check(fresh.playing == nil, "two files of that name: no guess")
        fresh.status = ["player": ["state": "playing", "index": 1, "track": "02.wav"]]; check(fresh.playing?.id == y2.id, "one of that name is it")

        // Up Next, for the menu bar: the rest of the queue etad has, then what stands below it in the playlist.
        let u = Player()
        try await wait("another empty playlist") { u.loading == 0 }
        u.ask = { _ in ["ok": true] }
        let five = (0..<5).map { n in var t = Track(URL(fileURLWithPath: a)); t.title = "\(n)"; t.playable = n != 2; return t }
        func next(_ most: Int = 3) -> [String] { u.upNext(most).map(\.title) }
        u.tracks = five; u.queue = [five[0], five[1]]
        check(next().isEmpty, "nothing plays: nothing is next")
        u.status = ["player": ["state": "paused", "index": 1]]
        check(next() == ["1", "3", "4"] && next(1) == ["1"], "the queue, then the playlist, without a song that can't play: \(next())")
        u.remove([five[1].id]); check(next() == ["1"], "a song taken off the playlist is still in etad's queue: \(next())")
        u.tracks = five; u.starting = five[3]
        check(next() == ["4"], "a song on its way: what is below it, not the old queue: \(next())")
        u.starting = nil; u.status = ["player": ["state": "playing", "index": 2]]; u.tracks = [five[0], five[1]]
        check(next().isEmpty, "the last song: nothing is next")

        // Play after Stop: the song that was stopped, unless another row was selected meanwhile.
        let z = Player()
        try await wait("an empty playlist") { z.loading == 0 }
        nonisolated(unsafe) var began: [Int] = [], commands: [String] = []
        z.send = { files, start in began.append(start); files.forEach { close($0.fd) }; return nil }
        z.ask = { if $0.hasPrefix("play") { usleep(200_000); commands.append($0) }; return ["ok": true] }
        z.tracks = (0..<4).map { _ in var t = Track(URL(fileURLWithPath: a)); t.playable = true; return t }
        func now(_ i: Int) { z.status = ["player": ["state": "playing", "index": i + 1, "position_s": 8.0, "duration_s": 9.0]] }
        func sends(_ n: Int, _ what: String) async throws { try await wait(what) { began.count == n && !z.busy } }
        check(!z.busy && z.next(nil) == 0 && z.next(2) == 2, "nothing was stopped: the selected row, or the first")
        z.picked = true; z.play(row: 1)
        check(z.busy, "a song on its way can be stopped")
        try await sends(1, "the song is sent")
        now(2); z.stop()
        check(!z.busy && z.next(nil) == 2, "the stopped song plays again")
        check(z.next(1) == 2, "also when the row that was double-clicked, songs ago, is still selected")
        z.picked = true
        check(z.next(0) == 0 && z.next(nil) == 2, "another row selected since plays")
        z.playPause(selected: nil)
        check(z.busy && began.count == 1 && commands.isEmpty, "Play right after Stop waits for the stop")
        try await sends(2, "and then starts the song")
        check(began == [1, 2] && commands == ["play stop", "play seek 8.0"], "the stopped one, without a toggle, from where it was: \(began) \(commands)")
        z.play(row: 3); z.stop()
        check(z.next(0) == 3 && !z.busy, "a song stopped on its way is the one to play again")
        try await Task.sleep(nanoseconds: 500_000_000)
        check(began.count == 2, "and it doesn't start by itself")
        z.remove([z.tracks[3].id])
        check(z.next(1) == 1 && z.next(nil) == 0, "a stopped song that left the playlist is forgotten")

        // The song that played last shows after Stop and after a restart, and Play starts it.
        do {
            func le(_ n: Int, _ size: Int) -> [UInt8] { (0..<size).map { UInt8(n >> (8 * $0) & 255) } }
            let head: [[UInt8]] = [Array("RIFF".utf8), le(36 + 44100, 4), Array("WAVEfmt ".utf8), le(16, 4), le(1, 2), le(1, 2), le(44100, 4), le(88200, 4), le(2, 2), le(16, 2), Array("data".utf8), le(44100, 4)]
            let wav = Data(Array(head.joined()) + [UInt8](repeating: 0, count: 44100))
            let one = dir.appendingPathComponent("last one.wav"), two = dir.appendingPathComponent("last two.wav"), wait4 = dir.appendingPathComponent("wait.wav").path
            for u in [one, two] { try wav.write(to: u) }
            nonisolated(unsafe) var sent: [[String]] = [], slow = 0.0, said: [String] = []
            func fresh(_ playlist: [URL]) -> Player {
                UserDefaults.standard.set(playlist.map(\.path), forKey: "playlist")
                let p = Player(); sent = []; said = []
                p.send = { files, start in sent.append([files[start].name]); files.forEach { if $0.fd >= 0 { close($0.fd) } }; return nil }
                p.ask = { if $0.hasPrefix("play") { usleep(UInt32(slow * 1e6)); said.append($0) }; return ["ok": true] }
                return p
            }
            UserDefaults.standard.removeObject(forKey: "lastPlayed")
            let p = fresh([one, two]); try await wait("two songs") { p.tracks.count == 2 }
            check(p.shown == nil && !p.away, "nothing was ever played")
            p.queue = p.tracks; p.status = ["player": ["state": "playing", "index": 2, "track": "last two.wav"]]
            check(p.shown?.url == two, "the song that plays shows")
            p.status = ["player": ["state": "playing", "index": 9, "track": "x.wav"]]; check(p.shown == nil, "not the last one while something unknown plays")
            p.status = [:]; check(p.shown?.url == two && p.next(nil) == 1, "at its end it stays, and Play starts it")
            p.queue = p.tracks; p.status = ["player": ["state": "playing", "index": 1, "track": "last one.wav", "position_s": 0.3]]; p.stop(); await p.moving?.value
            check(p.shown?.url == one && !p.busy, "after Stop it stays, too")
            let q = fresh([two, one])
            check(q.shown?.url == one && q.shown?.seconds == 0.5 && !q.busy, "and after a restart, with its length")
            check(q.shown.map { q.startsAt($0) } == 0.3, "and where it was")
            try await wait("the playlist is read") { q.tracks.count == 2 }
            q.playPause(selected: nil); try await wait("Play starts it there") { sent == [["last one.wav"]] && said == ["play seek 0.3"] }
            let r = fresh([two]); try await wait("a playlist without it") { r.tracks.count == 1 }
            r.playPause(selected: nil); try await wait("it joins the playlist and plays, from there too") { sent == [["last one.wav"]] && said == ["play seek 0.3"] && r.tracks.count == 2 }
            r.queue = r.tracks; r.status = ["player": ["state": "playing", "index": 2, "track": "last one.wav", "position_s": 0.6]]; r.stop(); await r.moving?.value   // of a longer file, whose name this one has by now
            let short = fresh([one]); try await wait("a file that got shorter") { short.tracks.count == 1 }
            check(short.shown.map { short.startsAt($0) } == 0, "its old place is behind its end")
            short.playPause(selected: nil); try await wait("it plays from its start") { sent == [["last one.wav"]] && !short.busy }; check(said.isEmpty, "without a jump: \(said)")
            mkfifo(wait4, 0o600)
            let s = fresh([URL(fileURLWithPath: wait4), one]); s.playPause(selected: nil)
            check(s.busy && sent.isEmpty, "Play waits while the playlist is still being read")
            await Task.detached { release(wait4) }.value
            try await wait("and then plays it, once in the playlist") { sent == [["last one.wav"]] && s.tracks.filter { $0.url == one }.count == 1 }
            try FileManager.default.removeItem(at: one)
            let t = fresh([two]); try await wait("its disk is away: name and length stay") { t.away && t.shown?.title == "last one" && t.shown?.seconds == 0.5 }
            t.playPause(selected: nil); try await wait("Play says so") { t.message?.hasPrefix("last one can't be reached") == true && !t.busy }
            check(sent.isEmpty && t.tracks.count == 1, "and starts nothing else")
            try wav.write(to: one); t.reach(); try await wait("the disk is back") { !t.away }

            // Quitting: comes back once the output is given back, but doesn't wait for ever.
            t.queue = t.tracks; t.status = ["player": ["state": "playing", "index": 1, "track": "last two.wav"]]; slow = 0.3
            await t.stop(within: 4); check(said == ["play stop"] && !t.busy, "quitting waits for the stop")
            t.status = ["player": ["state": "playing", "index": 1, "track": "last two.wav"]]; slow = 2; let from = Date()
            await t.stop(within: 0.3); check(from.timeIntervalSinceNow > -1.5, "but not for one that hangs")
            try await wait("which ends") { said.count == 2 }
            UserDefaults.standard.removeObject(forKey: "lastPlayed")
        }

        // At the end of what was sent the next song in the playlist follows, but not after Stop.
        var add = Track(URL(fileURLWithPath: a)); add.playable = true
        z.play(row: 2); try await sends(3, "the last song"); z.tracks.append(add)
        now(2); z.stop(); now(2)   // a late answer still shows it
        await z.poll()?.value; try await Task.sleep(nanoseconds: 500_000_000)
        check(began.count == 3 && !z.busy, "Stop in the last seconds: nothing follows")
        z.tracks.removeLast(); z.play(row: 2); try await sends(4, "once more"); z.tracks.append(add)
        commands = []; now(2); await z.poll()?.value
        try await sends(5, "without Stop the next one follows"); check(began.last == 3 && commands.isEmpty, "the right one, from its start, although it is the same file: \(commands)")

        // Quick clicks while the service or the NAS is slow: the last one counts. The service here is one with a state.
        final class Slow: @unchecked Sendable {
            let l = NSLock(); var log: [String] = [], at = -1, sending = 0.0, stops: [Double] = [], fails = false, refuseSeek = false, pos = 0.0, state = "playing", link = "STREAMING"   // link: to the receiver
            func ask(_ c: String) -> [String: Any] {
                if c == "play stop" { let d = l.withLock { stops.isEmpty ? 0 : stops.removeFirst() }; usleep(UInt32(d * 1e6)); l.withLock { log.append("stop"); at = -1 } }
                else if c.hasPrefix("play ") {
                    let refuse = l.withLock { () -> Bool in
                        log.append(String(c.dropFirst(5)))
                        if c == "play resume" { state = "playing" }
                        if c.hasPrefix("play seek ") {
                            if refuseSeek { return true }
                            pos = Double(c.dropFirst(10)) ?? -1
                        }
                        return false
                    }
                    if refuse { return ["ok": false, "error": "can't seek"] }
                }
                return l.withLock { c == "status" && at >= 0 ? ["ok": true, "live": true, "state": link, "player": ["state": state, "index": at + 1, "position_s": pos, "duration_s": 99.0]] : ["ok": true, "live": true] }
            }
            func send(_ f: [(name: String, fd: Int32)], _ i: Int) -> String? { f.forEach { close($0.fd) }; usleep(UInt32(sending * 1e6)); return l.withLock { if fails { return "no" }; log.append("start \(i)"); (at, pos, state) = (i, 0, "playing"); return nil } }
        }
        func clicked() async throws -> (Player, Slow) {
            for k in ["playlist", "lastPlace"] { UserDefaults.standard.removeObject(forKey: k) }; let p = Player(), s = Slow(); p.watched = true; p.send = { s.send($0, $1) }; p.ask = { s.ask($0) }
            try await Task.sleep(nanoseconds: 100_000_000); p.tracks = (0..<4).map { var t = Track(URL(fileURLWithPath: file("row \($0).wav"))); t.playable = true; return t }; return (p, s)
        }
        func pause(_ s: Double) async throws { try await Task.sleep(nanoseconds: UInt64(s * 1e9)) }
        func hears(_ p: Player, _ s: Slow, _ at: Double, _ state: String = "playing") async { s.l.withLock { (s.pos, s.state) = (at, state) }; await p.poll()?.value }
        do { let (p, s) = try await clicked(); s.sending = 0.4; p.play(row: 2); try await pause(0.2); p.stop(); try await pause(0.8)
            check(s.log == ["start 2", "stop"] && !p.busy && p.next(nil) == 2, "Stop while a song is handed over stops it: \(s.log)") }
        do { let (p, s) = try await clicked(); p.play(row: 1); try await pause(0.3); s.stops = [0.5, 0]; p.stop(); p.play(row: 2); p.stop(); p.play(row: 3); try await pause(1)
            check(s.log.last == "start 3" && s.at == 3, "a slow stop doesn't end the song after the next one: \(s.log)"); p.stop(); p.stop(); check(p.next(nil) == 3, "Stop twice forgets nothing") }
        do { let (p, s) = try await clicked(); p.play(row: 2); try await pause(0.3); p.stop(); s.fails = true; p.playPause(selected: nil); try await pause(0.4)
            check(!p.busy && p.next(nil) == 2, "a Play that failed starts the same song again") }
        do { let (p, s) = try await clicked(), pipe = dir.appendingPathComponent("album.wav"); mkfifo(pipe.path, 0o600); p.play(album: [pipe], from: 0)
            check(p.busy, "an album that is still being read can be stopped"); p.stop(); check(!p.busy, "and is, at once"); p.message = nil
            await Task.detached { release(pipe.path) }.value; try await wait("an album from the NAS is read") { p.loading == 0 }
            check(p.message == nil && !p.busy && s.log == ["stop"], "it doesn't start after a Stop") }   // it can't be played: play(row:) would say so
        do { let (p, s) = try await clicked(); s.sending = 0.2; p.play(row: 2); p.play(row: 2); try await pause(0.1); p.play(row: 2); try await pause(0.8)
            check(s.log == ["start 2"] && p.playing?.id == p.tracks[2].id, "a double or triple click starts a song once: \(s.log)") }
        do { let (p, _) = try await clicked(), n = p.tracks.count, two = [a, c].map { URL(fileURLWithPath: $0) }; p.play(album: two, from: 1); p.play(album: two, from: 1)
            try await wait("both clicks' albums are read") { p.loading == 0 }; check(p.tracks.count == n + 2, "an album clicked twice joins the playlist once") }
        do { let (p, s) = try await clicked(); p.play(row: 2); try await pause(0.3); p.playTo(nil); await p.moving?.value
            check(s.log == ["start 2", "stop"] && !p.busy && p.next(0) == 2, "Play To another output stops the song, and Play starts it again there: \(s.log)") }

        // A song goes on where it was, whatever stopped it.
        do { let (p, s) = try await clicked(); p.play(row: 2); try await pause(0.3); await hears(p, s, 42); p.stop()
            check(p.shown.map { p.startsAt($0) } == 42, "its place shows after Stop"); p.playPause(selected: nil); try await pause(0.3)
            check(s.log == ["start 2", "stop", "start 2", "seek 42.0"], "Play goes on there: \(s.log)")
            await hears(p, s, 0); check(p.startsAt(p.tracks[2]) == 42, "not yet there, the service says 0: that is no place")
            s.at = 1; await hears(p, s, 0, "loading"); check(p.startsAt(p.tracks[2]) == 42, "nor has the next song one while it loads")
            s.at = 2; await hears(p, s, 60); check(abs(Player().startsAt(p.tracks[2]) - 60) < 5, "without a Stop, as after a crash, it is a few seconds off at most")
            s.log = []; p.playTo(nil); p.playPause(selected: nil); try await pause(0.3); check(s.log == ["stop", "start 2", "seek 60.0"], "Play To another output: it goes on there: \(s.log)")
            p.stop(); try await pause(0.2); s.log = []; s.sending = 0.4; p.playPause(selected: nil); try await pause(0.2); p.stop(); try await pause(0.8)
            check(s.log == ["start 2", "seek 60.0", "stop"] && !p.busy && s.at == -1, "Stop while it is handed over comes after the jump: \(s.log)") }
        do { let (p, s) = try await clicked(); p.play(row: 2); try await pause(0.3); await hears(p, s, 42); p.play(row: 1); try await pause(0.3); p.stop(); p.playPause(selected: nil); try await pause(0.3)
            check(s.log == ["start 2", "start 1", "stop", "start 1"], "another song starts at its start, and doesn't get the place of the one before: \(s.log)")
            await hears(p, s, 50); s.at = -1; await p.poll()?.value; p.playPause(selected: nil); try await pause(0.3)
            check(s.log.suffix(2) == ["start 1", "seek 50.0"], "a service that died in the middle of a song: \(s.log)")
            p.play(row: 3); try await pause(0.3); await hears(p, s, 98); s.at = -1; await p.poll()?.value
            check(!p.busy && p.startsAt(p.tracks[3]) == 0 && Player().startsAt(p.tracks[3]) == 0, "a song that ended by itself has no place")
            p.playPause(selected: nil); try await pause(0.3); check(s.log.last == "start 3", "and starts anew: \(s.log)") }
        do { let (p, s) = try await clicked(), pipe = dir.appendingPathComponent("asked before.wav"); mkfifo(pipe.path, 0o600); p.play(row: 2); try await pause(0.3); await hears(p, s, 42)
            p.play(album: [pipe], from: 0); p.play(row: 2); await Task.detached { release(pipe.path) }.value; try await wait("an album was read meanwhile") { p.loading == 0 }
            check(s.log == ["start 2"] && p.message == nil && p.playing?.id == p.tracks[2].id, "the song that plays, asked for again, plays on: \(s.log)")
            await hears(p, s, 43, "paused"); p.play(row: 2); try await pause(0.3); check(s.log == ["start 2", "resume"] && !p.paused, "and when it was paused, too: \(s.log)")
            s.link = "READY"; await hears(p, s, 44); s.log = []; p.play(row: 2); try await pause(0.3); check(s.log == ["start 2", "seek 44.0"], "another computer took the receiver: the song takes it back, and goes on: \(s.log)")
            await hears(p, s, 45, "paused"); s.log = []; p.play(row: 2); try await pause(0.3); check(s.log == ["resume"], "paused, it needs no new start for that: \(s.log)") }
        do { let (p, s) = try await clicked()
            var dsd = Track(url: URL(fileURLWithPath: file("row 4.dsf")), title: "Row 4", artist: "", format: "DSD64")
            dsd.seconds = 90; dsd.playable = true; p.tracks.append(dsd)
            p.play(row: 4); try await pause(0.3); await hears(p, s, 12); p.stop()
            check(p.startsAt(p.tracks[4]) == 12, "a DSD song keeps its place")
            p.playPause(selected: nil); try await pause(0.3)
            check(s.log.suffix(2) == ["start 4", "seek 12.0"], "and goes on there, like any other song: \(s.log)") }
        do { let (p, s) = try await clicked(); s.refuseSeek = true
            p.play(row: 2); try await pause(0.3); await hears(p, s, 42); p.stop(); s.log = []
            p.playPause(selected: nil); try await pause(0.3)
            check(s.log.contains("start 2") && s.at == 2 && p.busy, "if the place can't be found, the song still starts: \(s.log)") }
        do { let (p, s) = try await clicked(); p.watched = false; p.play(row: 1); try await pause(0.5); check(p.player != nil && s.at == 1, "a song that starts with the window hidden is noticed") }
        UserDefaults.standard.removeObject(forKey: "playlist")

        let t0 = Date(), same = sideBySide(Array(0..<64)) { i -> Int in usleep(50_000); return i }
        check(same == Array(0..<64) && -t0.timeIntervalSinceNow < 1.5, "64 slow answers take the time of a few, in order")
        check(Etad.opened([URL(fileURLWithPath: a), dir.appendingPathComponent("none.wav")]).map { $0.fd >= 0 } == [true, false], "a missing file keeps its place")

        // An output of this Mac: the second process, played here by a script that answers as Output.c does.
        let fake = dir.appendingPathComponent("fake"), told = dir.appendingPathComponent("told").path
        try """
        #!/bin/sh
        while IFS= read -r l; do
            echo "$l" >> '\(told)'
            case "$l" in
            status) echo '{"ok":true,"stuck":false,"trouble":"","trouble_at":0,"volume":0.500,"exact":true,"player":{"state":"playing","track":"a.wav","index":1,"count":2,"format":"S24_3","rate":96000,"dsd_rate":0,"dop":false,"position_s":1.0,"duration_s":9.0,"bit_perfect":true}}';;
            "play stop") exit 0;;
            *) echo '{"ok":true}';;
            esac
        done
        """.write(to: fake, atomically: true, encoding: .utf8)
        chmod(fake.path, 0o755)
        let h = Here()
        h.program = fake
        check(h.device == nil && h.ask("play pause")["ok"] as? Bool == false, "no output of this Mac until one is chosen")
        h.choose(.init(id: "x", name: "My DAC"))
        check(h.play([URL(fileURLWithPath: a), URL(fileURLWithPath: c)], start: 1) == nil, "songs go to the second process")
        let st = h.state()
        check(st.player?["index"] as? Int == 2 && st.player?["format"] as? String == "24-bit packed" && st.volume == 0.5, "its answer reads like etad's: \(st)")
        let next = h.ask("play next")["ok"] as? Bool == true, heard = try String(contentsOfFile: told, encoding: .utf8)
        check(next && heard == "play convert on\nplay files 1\t\(a)\t\(c)\nstatus\nplay next\n", "commands arrive as they are: \(heard)")
        _ = h.ask("play stop")
        check(h.state().trouble.hasPrefix("My DAC: ") && h.state().player == nil, "one that ends is noticed: \(h.state().trouble)")
        check(Here().device?.name == "My DAC", "the choice is remembered")
        h.choose(nil)
        check(Here().device == nil, "and so is going back to a receiver")
        h.choose(.init(id: "x", name: "My DAC"))
        h.convert(true)
        UserDefaults.standard.set(40.0, forKey: "volume")
        try "".write(toFile: told, atomically: true, encoding: .utf8)
        _ = h.play([URL(fileURLWithPath: a)], start: 0); _ = h.play([URL(fileURLWithPath: a)], start: 0); h.setVolume(); h.convert(false)
        UserDefaults.standard.removeObject(forKey: "volume")
        let words = try String(contentsOfFile: told, encoding: .utf8)
        check(words == "play volume 40\nplay convert on\nplay files 0\t\(a)\nplay files 0\t\(a)\nplay volume 40\nplay convert off\n", "to convert or not is said once at the start, and when it changes: \(words)")
        h.rate(96000)
        check(Here.rate("x") == 96000 && Here.rate("y") == 0, "a sample rate is remembered for its own output")
        h.choose(.init(id: "x", name: "My DAC"))
        try "".write(toFile: told, atomically: true, encoding: .utf8)
        _ = h.play([URL(fileURLWithPath: a)], start: 0)
        let first = try String(contentsOfFile: told, encoding: .utf8)
        check(first.hasPrefix("play only 96000\n"), "and said before the first song: \(first)")
        UserDefaults.standard.removeObject(forKey: "rates")
        var f = Feed(); f.on = true; f.pick("strong"); f.keep("x")
        check(Feed.of("x") == f && !Feed.of("y").on && f.command == "play feed 4.500 700 280", "crossfeed is remembered for its own output: \(f.command)")
        f.hz = 900; f.keep("x"); f = Feed.of("x"); check(f.mode == "custom" && f.command == "play feed 4.500 900 280", "a preset with values of one's own, of an earlier version, is Custom: \(f.mode) \(f.command)")
        f.pick("low"); f.keep("x"); f = Feed.of("x"); check(f.shown == "low" && f.command == "play feed 9.500 700 280", "Low: \(f.command)")
        f.pick("custom"); check(f.command == "play feed 4.500 900 280", "Custom comes back with its own values: \(f.command)")
        f.on = false; check(f.shown == "off" && f.mode == "custom" && f.command == "play feed off", "Off keeps the mode"); f.on = true
        for (old, now) in [("light", "low"), ("mono", "medium")] {   // as an earlier version kept them, without own
            UserDefaults.standard.set(Data(#"{"on":true,"mode":"\#(old)","db":\#(old == "light" ? 9.5 : 6),"hz":700,"us":280,"res":1,"src":1}"#.utf8), forKey: "crossfeed x")
            let was = Feed.of("x"); check(was.on && was.mode == now, "\(old) of an earlier version: \(was.mode)")
        }
        f.pick("strong"); f.keep("x")
        f.mode = "resistor"; check(f.command == "play feed 6.021 0 0", "a resistor at first: \(f.command)"); f.res = 6; f.src = 0; check(f.command == "play feed 120.000 0 0", "a resistor of 1 MΩ behind 1 Ω: \(f.command)")
        h.choose(.init(id: "x", name: "My DAC"))
        try "".write(toFile: told, atomically: true, encoding: .utf8)
        _ = h.play([URL(fileURLWithPath: a)], start: 0)
        let fed = try String(contentsOfFile: told, encoding: .utf8)
        check(fed.hasPrefix("play feed 4.500 700 280\n"), "and said before the first song: \(fed)")
        UserDefaults.standard.removeObject(forKey: "crossfeed x")
        check(Here.dsd([44100, 96000]) == [] && Here.dsd([176400]) == [64] && Here.dsd([192000, 384000]) == [64, 128], "DSD where DoP fits")
        h.choose(nil)

        // The output goes away: its message says "press play", which has to start the same song.
        let says = dir.appendingPathComponent("says"), ends = dir.appendingPathComponent("ends")
        func say(_ trouble: Int, _ player: String) throws { try #"{"ok":true,"stuck":false,"trouble":"\#(trouble > 0 ? "My DAC isn't connected." : "")","trouble_at":\#(trouble),"volume":0.5,"exact":true,"player":\#(player)}"#.appending("\n").write(to: says, atomically: true, encoding: .utf8) }
        try "#!/bin/sh\nwhile IFS= read -r l; do case \"$l\" in status) cat '\(says.path)';; *) echo \"$l\" >> '\(told)'; echo '{\"ok\":true}';; esac; done\n".write(to: ends, atomically: true, encoding: .utf8)
        chmod(ends.path, 0o755)
        let ourOwn = Here.shared.program
        Here.shared.program = ends; Here.shared.choose(.init(id: "x", name: "My DAC"))
        do { let (p, _) = try await clicked(), on = #"{"state":"playing","track":"row 2.wav","index":2,"count":4,"format":"S16","rate":44100,"position_s":1.0,"duration_s":9.0}"#; try say(0, on); p.play(row: 2)
            try await wait("a song plays on this Mac's output") { p.playing?.id == p.tracks[2].id && p.starting == nil }
            try say(5, "null"); await p.poll()?.value
            check(p.message == "My DAC isn't connected." && !p.busy && p.next(nil) == 2 && p.next(0) == 2, "the output is gone: Play starts the same song again")
            try "".write(toFile: told, atomically: true, encoding: .utf8); try say(5, on); p.playPause(selected: nil); try await wait("it is back") { p.playing?.id == p.tracks[2].id && p.starting == nil }
            let words = try String(contentsOfFile: told, encoding: .utf8); check(words.hasPrefix("play files 2\t") && words.hasSuffix("\nplay seek 1.0\n"), "from where it was: \(words)")
            p.play(row: 2); try await pause(0.3); check(try String(contentsOfFile: told, encoding: .utf8) == words, "asked for again, it plays on here too")
            p.message = nil; try say(6, "null"); p.play(row: 1); try await wait("it is still gone") { p.message != nil && !p.busy }
            check(p.next(nil) == 1, "also a song that never began") }
        Here.shared.choose(nil); Here.shared.program = ourOwn
        print("this Mac's outputs:", Here.all().map { ($0.name, Here.rates($0.id)) })

        // What isn't bit-perfect plays too, and is called what it is.
        func made(_ how: String, _ name: String) throws -> Track {
            let from = dir.appendingPathComponent("two.wav"), to = dir.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: from.path) {
                func le(_ v: Int, _ n: Int) -> Data { Data((0..<n).map { UInt8(v >> (8 * $0) & 255) }) }
                let pcm = Data((0..<44_100 * 4).map { UInt8(truncatingIfNeeded: $0 / 64) })
                let parts: [Data] = [Data("RIFF".utf8), le(36 + pcm.count, 4), Data("WAVEfmt ".utf8), le(16, 4), le(1, 2), le(2, 2), le(44_100, 4), le(176_400, 4), le(4, 2), le(16, 2), Data("data".utf8), le(pcm.count, 4), pcm]
                try Data(parts.joined()).write(to: from)
            }
            let c = Process(); c.executableURL = URL(fileURLWithPath: "/usr/bin/afconvert"); c.arguments = how.split(separator: " ").map(String.init) + [from.path, to.path]
            try c.run(); c.waitUntilExit(); return Track(to)
        }
        let kinds = [("-f m4af -d aac", "x.m4a", "AAC 44.1"), ("-f WAVE -d LEF32", "f.wav", "WAV float/44.1"), ("-f WAVE -d LEI16 -c 1", "m.wav", "WAV 16/44.1 mono"), ("-f WAVE -d LEI16", "s.wav", "WAV 16/44.1")]
        for (how, name, format) in kinds { let t = try made(how, name); check(t.playable && t.format == format, "\(name) plays: \(t.format)") }
        let wma = URL(fileURLWithPath: "../tests/tagged.wma"), w = Track(wma)   // run in mac/
        check(w.playable && w.format == "WMA 44.1" && w.title == "Lattice" && w.artist == "Odalys" && w.album == "Ember" && abs(w.seconds - 2) < 0.1, "WMA plays, with its tags: \(w.format), \(w.title)")
        check(audioFiles([wma]).count == 1, "and is music in a folder")
        var pro = try Data(contentsOf: wma)
        let kind = pro.range(of: Data([0x61, 1, 2, 0, 0x44, 0xAC]))!.lowerBound, pro_ = dir.appendingPathComponent("pro.wma")
        pro[kind] = 0x62; try pro.write(to: pro_)
        check(!Track(pro_).playable && Track(pro_).format == "WMA Pro", "WMA Pro doesn't, and says so: \(Track(pro_).format)")
        r.tracks = [try made(kinds[0].0, "y.m4a")]
        r.status = ["player": ["format": "24-bit packed", "rate": 44_100, "track": "y.m4a", "bit_perfect": false]]
        check(r.quality == "Not bit-perfect · AAC 44.1", "never called bit-perfect: \(r.quality ?? "-")")
        r.status = ["player": ["format": "16-bit", "rate": 44_100, "track": "y.m4a", "bit_perfect": false, "to_rate": 44_100, "to_bits": 24, "loud": 40]]
        check(r.quality == "Volume 40 % · Dithered to 24-bit / 44.1 kHz", "the volume is shown: \(r.quality ?? "")")
        r.status = ["player": ["format": "16-bit", "rate": 44_100, "track": "s.wav", "bit_perfect": false, "plain": true]]
        check(r.quality?.lowercased().contains("perfect") == false, "a Mac's own speakers: only the format: \(r.quality ?? "-")")
        r.status = ["player": ["format": "16-bit", "rate": 44_100, "track": "y.m4a", "bit_perfect": true]]
        check(r.quality == "Bit-perfect · 16-bit / 44.1 kHz", "and what is, still is")
        r.status = ["player": ["format": "16-bit", "rate": 44_100, "track": "s.wav", "bit_perfect": false, "crossfeed": true, "to_rate": 44_100, "to_bits": 24]]
        check(r.quality == "Crossfeed · Dithered to 24-bit / 44.1 kHz", "crossfeed on its way to a receiver: \(r.quality ?? "-")")
        r.status = ["player": ["format": "24-bit packed", "rate": 88_200, "track": "d.dsf", "dsd_rate": 11_289_600, "dop": false, "bit_perfect": false]]
        check(r.quality == "DSD256 · Converted to PCM, 24-bit / 88.2 kHz", "DSD for a DAC that takes none: \(r.quality ?? "-")")

        // The crossfeed switch: what it is set to shows at once, for a receiver and for an output of this Mac, and each has its own.
        for k in ["convert", "crossfeed x", "crossfeed receiver"] { UserDefaults.standard.removeObject(forKey: k) }
        let away = Player(); var said: [String] = []
        away.ask = { if $0.hasPrefix("play feed") { said.append($0) }; return ["ok": true, "crossfeed": "off"] }
        away.status = ["crossfeed": "off"]
        let there = Crossfeed.shared.of(away)
        check(!there.wrappedValue.on, "off at first")
        there.wrappedValue.on = true
        check(there.wrappedValue.on, "on before the service answers")
        try await Task.sleep(for: .milliseconds(500))
        check(said == ["play feed 6.000 700 280"], "a receiver's is said to the service, once: \(said)")
        try await Task.sleep(for: .milliseconds(2200))
        check(!there.wrappedValue.on, "and then what the service says counts")

        // The switch in the bar: crossfeed, dither and the DSD mode together, and off, as ETA is when it is new.
        let chosen = ["modes dither", "modes dsd", "modes dsd x", "rates"]
        for k in chosen { UserDefaults.standard.removeObject(forKey: k) }
        var asks = Set<String>()
        let one = NSLock()   // each command comes on a thread of its own
        away.ask = { c in if c != "status", c != "peers", c != "interfaces" { one.withLock { _ = asks.insert(c) } }; return ["ok": true] }
        away.status = ["crossfeed": "off", "dither": "auto", "dsd": "auto"]
        let cross = Crossfeed.shared
        check(!cross.modes(away), "the modes are off at first")
        cross.setModes(away, true)
        check(cross.modes(away), "on at once")
        try await Task.sleep(for: .milliseconds(400))
        check(asks == ["play feed 6.000 700 280", "dither on"], "on: crossfeed and dither: \(asks)")
        away.status = ["crossfeed": "6 700 280", "dither": "on", "dsd": "dop"]; asks = []
        cross.setModes(away, false)
        try await Task.sleep(for: .milliseconds(400))
        check(asks == ["play feed off", "dither auto", "dsd auto"], "off: all as when new: \(asks)")
        away.status = ["crossfeed": "off", "dither": "auto", "dsd": "auto"]; asks = []
        cross.setModes(away, true)
        try await Task.sleep(for: .milliseconds(400))
        check(asks == ["play feed 6.000 700 280", "dither on", "dsd dop"], "on again: the DSD mode chosen before: \(asks)")
        try await Task.sleep(for: .milliseconds(2200))
        away.status = ["crossfeed": "off", "dither": "on", "dsd": "auto"]
        check(cross.modes(away), "dither alone counts as on")
        let rows = cross.effects(away)
        check(rows.map(\.id) == ["crossfeed", "dither", "dsd", "eta filter"] && rows[1].on && rows[1].value == "On" && !rows[3].ready, "the DSP window: each effect of a receiver, dither on, the ETA Filter not yet: \(rows.map(\.id))")
        asks = []
        if case .choice(let now, _) = rows[1].control { now.wrappedValue = "off" }
        try await Task.sleep(for: .milliseconds(300))
        check(asks == ["dither off"], "its dither menu tells the service: \(asks)")

        // Radio: a queue of one without an end. Pause is Stop, and Play comes back to the station, not to the playlist.
        let air = Player(); air.ask = { _ in ["ok": true] }
        let jazz = Station.jazz88, other = Station(id: "2", name: "Salt/Pine", url: URL(string: "http://127.0.0.1:9/x")!, place: "Berlin", codec: "MP3")
        UserDefaults.standard.removeObject(forKey: "stations"); Stations.shared.mine = [other]
        air.status = ["ok": true]; air.play(other)
        check(air.message?.contains("too old") == true && air.starting == nil, "an older service for the receiver can't play it, and says so")
        air.message = nil
        check(!air.radio("play toggle"), "without a station a command is the player's")
        air.queue = [Track(other, format: "MP3 44.1", song: "Rope and Tide")]
        air.status = ["ok": true, "live": true, "player": ["index": 1, "track": "Salt/Pine", "state": "playing", "position_s": 5.0, "duration_s": 0.0, "bit_perfect": false, "format": "24-bit packed", "rate": 44100]]
        check(air.playing?.title == "Rope and Tide" && air.playing?.artist == "Salt/Pine" && air.song == "Rope and Tide" && air.quality == "Not bit-perfect · MP3 44.1", "the song, then the station, and what it is")
        check(Track(jazz).title == "Jazz 88.3 KSDS" && Track(other).url.lastPathComponent == "Salt-Pine", "without a song: the station and its place")
        check(air.radio("play seek 9") && air.radio("play resume") && air.busy && !air.radio("play volume 40"), "it can't be wound, and the volume is the player's")
        check(air.radio("play pause") && air.player == nil && air.stopped?.station == other, "pause stops it")
        air.status = ["ok": true, "live": true]; air.playPause(selected: nil)
        check(air.starting?.station == other && air.busy, "and Play connects again")
        air.stop(); check(!air.busy, "Stop while it connects")
        air.picked = true   // the window has taken the mark off a row that was selected long ago
        air.playPause(selected: nil); check(air.starting?.station == other, "a mark that went is no choice: Play connects again"); air.stop()

        // A station's news counts while it is on, also when an album that can't be played was asked for, and no longer.
        func tuned(_ p: Player, _ s: Slow) async -> Int {   // as after `.ready`, but without the directory and the pipe: its news comes from here
            p.play(other); p.radio?.stream.stop(); p.radio?.ready = true; p.queue = [Track(other)]; p.starting = nil; s.l.withLock { s.at = 0 }; await p.poll()?.value
            check(p.playing?.station == other, "a station plays"); return p.asked
        }
        do { let (p, s) = try await clicked(); p.play(row: 2); try await pause(0.3); await hears(p, s, 42); p.stop(); try await pause(0.2); _ = await tuned(p, s); await hears(p, s, 60); s.log = []
            p.play(row: 2); try await pause(0.3); check(s.log == ["start 2", "seek 42.0"] && p.playing?.id == p.tracks[2].id, "after the radio a song goes on where it was: \(s.log)") }
        do { let (p, s) = try await clicked(); p.play(row: 2); try await pause(0.3); await hears(p, s, 42); p.stop(); try await pause(0.2); s.log = []
            p.play(other); try await pause(0.2)
            check(!s.log.contains(where: { $0.hasPrefix("seek") }), "Play on the radio connects to what is on now, without a jump: \(s.log)")
            p.radio?.stream.stop(); p.stop() }
        let bad = [URL(fileURLWithPath: c)]   // an empty file
        do { let (p, s) = try await clicked(), mine = await tuned(p, s); p.play(album: bad, from: 0)
            try await wait("an album whose song can't be played") { p.message?.hasPrefix("c: ") == true }
            p.radio(other, mine, .title("Blue")); p.radio(other, mine, .lost)
            check(p.playing?.title == "Blue" && p.waiting && s.log.isEmpty, "the station plays on, with its titles")
            p.radio(other, mine, .over("gone")); check(p.message == "Salt/Pine: gone" && p.player == nil && p.stopped?.station == other, "and says why it ends")
            p.radio(other, mine, .lost); check(!p.waiting, "nothing is heard of it after that") }
        do { let (p, _) = try await clicked(); p.play(other); p.play(album: bad, from: 0); check(p.radio?.stream == nil, "a station that still connects gives way to an album at once")
            try await wait("which can't be played") { p.message != nil }; check(!p.busy, "and nothing goes on without a Stop button") }
        do { let (p, s) = try await clicked(), mine = await tuned(p, s), pipe = dir.appendingPathComponent("later.wav"); mkfifo(pipe.path, 0o600); p.play(album: [pipe], from: 0)
            p.radio(other, mine, .over("gone")); check(p.opening == p.asked, "a station that ends while an album is read doesn't keep it from playing")
            await Task.detached { release(pipe.path) }.value; try await wait("it is read") { p.loading == 0 } }
        do { let (p, s) = try await clicked(); p.play(row: 2); try await pause(0.3); p.play(other); p.radio(other, p.asked, .over("gone"))
            check(p.message == "Salt/Pine: gone" && p.starting == nil && p.playing?.id == p.tracks[2].id && s.log == ["start 2"], "a station that isn't there leaves the song before it alone: \(s.log)")
            p.stop(); p.play(other); p.radio(other, p.asked, .over("gone")); check(!p.busy && p.stopped?.station == other, "with nothing before it, it is what Play tries again")
            p.starting = p.tracks[1]; check(p.named(other, "MP3 44.1").station == other, "a station that is handed over late isn't called like the song asked for since") }

        // Paused, a station has no player, but the media keys are still its. Paused by `eta`, the player still has it.
        do { let (p, s) = try await clicked(); _ = await tuned(p, s)
            p.run("play pause"); check(p.player == nil && p.quiet?.station == other, "a paused station is still there for the media keys")
            p.run("play pause"); check(!p.busy, "pausing it twice changes nothing")
            p.run("play toggle"); check(p.starting?.station == other && p.quiet?.station == other, "the same key connects again")
            p.run("play toggle"); check(!p.busy && p.quiet?.station == other, "and pauses it on its way")
            p.run("play resume"); check(p.starting?.station == other, "Play connects too")
            p.stop(); check(p.quiet == nil && p.stopped?.station == other, "after Stop the keys are others'") }
        // Its pipe to this Mac's own output goes with it, also when nobody has opened it yet: the second process would wait for it.
        func pipes() -> Int { ((try? FileManager.default.contentsOfDirectory(atPath: NSTemporaryDirectory())) ?? []).filter { $0.hasPrefix("eta-radio-") }.count }
        Here.shared.program = ends; Here.shared.choose(.init(id: "x", name: "My DAC")); try say(0, "null")
        do { let (p, _) = try await clicked(), were = pipes(); p.play(other); p.radio?.stream.stop(); p.radio(other, p.asked, .ready("MP3 44.1"))
            try await wait("a station is handed over") { pipes() == were + 1 && p.starting == nil }
            p.stop(); check(pipes() == were, "stopped before its sound comes, a station leaves no pipe") }
        Here.shared.choose(nil); Here.shared.program = ourOwn
        for press in ["toggle", "resume", "Play in the window"] { let (p, s) = try await clicked(); _ = await tuned(p, s); p.status["player"] = ["state": "paused", "index": 1]
            p.run("play pause"); check(p.paused, "paused from outside, it stays paused")
            if press.count > 6 { p.playPause(selected: nil) } else { p.run("play \(press)") }
            check(p.starting?.station == other, "and plays again: \(press)"); p.stop() }
        UserDefaults.standard.removeObject(forKey: "stations")

        UserDefaults.standard.set(false, forKey: "convert"); Here.shared.choose(.init(id: "x", name: "My DAC"))
        let ours = Player(); ours.ask = { _ in ["ok": true] }
        let own = Crossfeed.shared.of(ours)
        check(ours.here?.id == "x" && !own.wrappedValue.on, "an output's own is off")
        own.wrappedValue.on = true
        check(own.wrappedValue.on && Feed.of("x").on && UserDefaults.standard.bool(forKey: "convert"), "its first click counts, and turns on Convert When Needed")
        own.wrappedValue.on = false
        check(!own.wrappedValue.on && !Feed.of("x").on, "and off again")
        UserDefaults.standard.set(["x": 128], forKey: "rates")
        check(cross.modes(ours), "an output's DSD counts as on")
        cross.setModes(ours, false); try await Task.sleep(for: .milliseconds(300))
        check(Here.rate("x") == 0 && UserDefaults.standard.bool(forKey: "convert"), "off: its own sample rate, and Convert When Needed stays")
        cross.setModes(ours, true); try await Task.sleep(for: .milliseconds(300))
        check((UserDefaults.standard.dictionary(forKey: "rates") as? [String: Int])?["x"] == 128 && cross.of(ours).wrappedValue.on, "on: DSD and crossfeed are back")
        let here = cross.effects(ours)
        check(here.map(\.id) == ["crossfeed", "dither", "volume", "rate", "eta filter"] && here[3].value == "DSD128" && here[1].on, "an output's DSP window: its dither is on with crossfeed, and its DSD shows: \(here.map(\.value))")
        Here.shared.choose(nil)
        for k in ["convert", "crossfeed x", "crossfeed receiver"] + chosen { UserDefaults.standard.removeObject(forKey: k) }
        try await rings(dir, check)
    }
}

// MARK: The radio from a song

/// A player with a queue, as etad has one: a start replaces all of it. Each song has 100 s, and the test says where it is.
final class Deck: @unchecked Sendable {
    private let l = NSLock()
    private var queue: [String] = [], at = -1, shown = -1, place = 0.0, paused = false, log: [String] = []
    var late = false { didSet { l.withLock { if !late { shown = at } } } }   // its status still shows the song before
    var fails = false
    var streams = false   // as etad says while it sends to a receiver
    var said: [String] { l.withLock { log } }
    var has: [String] { l.withLock { queue } }
    func goes(to s: Double) { l.withLock { place = s } }
    func ends() { l.withLock { at = at + 1 < queue.count ? at + 1 : -1; shown = at; place = 0 } }   // the song does, by itself
    func ask(_ c: String) -> [String: Any] {
        l.withLock {
            if c.hasPrefix("play ") {
                log.append(String(c.dropFirst(5)))
                switch c {
                case "play next": at = at + 1 < queue.count ? at + 1 : -1; place = 0
                case "play prev": at = max(0, at - 1); place = 0
                case "play toggle": paused.toggle()
                case "play resume": paused = false
                case _ where c.hasPrefix("play seek "): place = Double(c.dropFirst(10)) ?? 0
                default: at = -1
                }
                if !late || at < 0 { shown = at }
            }
            return shown < 0 ? ["ok": true, "live": true] : ["ok": true, "live": true, "state": streams ? "STREAMING" : "", "player": ["state": paused ? "paused" : "playing", "track": queue[shown], "index": shown + 1, "position_s": place, "duration_s": 100.0]]
        }
    }
    func send(_ f: [(name: String, fd: Int32)], _ i: Int) -> String? {
        f.forEach { if $0.fd >= 0 { close($0.fd) } }
        return l.withLock {
            log.append("start \(f[i].name)")
            if fails || f[i].fd < 0 { return "can't open this song" }
            queue = f.map(\.name); at = i; shown = i; place = 0; paused = false
            return nil
        }
    }
}

extension PlaylistTest {
    @MainActor static func rings(_ dir: URL, _ check: (Bool, String) -> Void) async throws {
        func le(_ v: Int, _ n: Int) -> [UInt8] { (0..<n).map { UInt8(v >> (8 * $0) & 255) } }
        let head: [[UInt8]] = [Array("RIFF".utf8), le(36 + 8820, 4), Array("WAVEfmt ".utf8), le(16, 4), le(1, 2), le(1, 2), le(44100, 4), le(88200, 4), le(2, 2), le(16, 2), Array("data".utf8), le(8820, 4)]
        let wav = Data(head.joined()) + Data(count: 8820)
        func file(_ n: String) throws -> URL { let u = dir.appendingPathComponent(n); try wav.write(to: u); return u }
        let old = try (0..<4).map { try file("old\($0).wav") }
        let library = try (0..<80).map { i in
            MixSong(path: try file("s\(i).wav").path, title: "s\(i)", artist: ["Bright Cartography", "Copper Fable", "Velvet Parallax"][i % 3], album: ["Atlas of Small Rooms", "Ultramarine"][i % 2] + " \(i / 6)", genre: "", bpm: nil)
        }
        var log: [String] = []
        /// Four songs, one of them plays, and a library to shuffle; no add-on.
        func tuned(_ plays: Int? = 1) async throws -> (Player, Deck) {
            for k in ["playlist", "lastPlayed", "lastPlace"] { UserDefaults.standard.removeObject(forKey: k) }
            let p = Player(), d = Deck()
            p.watched = true; p.ask = { d.ask($0) }; p.send = { d.send($0, $1) }
            p.rings.library = { library }; p.rings.addOn = { throw SuggestAddon.Failure.missing }
            p.rings.log = { e, t, m in log.append("\(e.kind == .listen ? "listen" : "skip") \(t.title) \(m)") }
            log = []
            try await until(p) { p.loading == 0 }
            p.tracks = old.map { Track($0) }
            if let plays { p.play(row: plays); try await until(p) { p.starting == nil && p.playing?.id == p.tracks[plays].id } }
            return (p, d)
        }
        func until(_ p: Player, _ done: () -> Bool) async throws { for _ in 0..<200 where !done() { await p.poll()?.value; try await Task.sleep(for: .milliseconds(30)) } }
        /// With the radio on, and its songs found.
        func on() async throws -> (Player, Deck) { let (p, d) = try await tuned(); p.rings.start(.shuffle); try await until(p) { p.rings.on != nil }; return (p, d) }
        /// The same, with its first song playing.
        func begun() async throws -> (Player, Deck) { let (p, d) = try await on(); p.run("play next"); try await until(p) { p.starting == nil && p.playing?.id == p.tracks[2].id }; return (p, d) }
        func names(_ p: Player) -> [String] { p.tracks.map(\.url.lastPathComponent) }
        func open() -> Int { (0..<2048).filter { fcntl(Int32($0), F_GETFD) >= 0 }.count }
        func rest(_ s: Double) async throws { try await Task.sleep(for: .seconds(s)) }

        // It starts while a song plays: that song plays on, and the player gets the radio at its end.
        do { let (p, d) = try await on(), n = names(p)
            check(d.said == ["start old1.wav"] && p.playing?.title == "old1" && p.rings.finding == nil, "a radio starts, and the song that plays isn't started again: \(d.said)")
            check(n.count == 29 && Array(n[0...1]) == ["old0.wav", "old1.wav"] && Array(n[27...]) == ["old2.wav", "old3.wav"] && n[2..<27].allSatisfy { $0.hasPrefix("s") }, "its songs stand right below that one, the rest of the playlist below them: \(n)")
            check(UserDefaults.standard.stringArray(forKey: "playlist") == p.tracks.map(\.url.path), "and that is saved")
            d.goes(to: 90); await p.poll()?.value; try await rest(0.3)
            check(d.said.count == 1, "10 s before its end nothing is sent yet")
            d.goes(to: 99.8); try await until(p) { p.starting == nil && d.said.count == 2 }
            check(d.said == ["start old1.wav", "start " + n[2]] && p.playing?.id == p.tracks[2].id, "at its end the radio's first song starts: \(d.said)")
            check(d.has == Array(n[..<27]), "the player's queue ends with the radio's last song: \(d.has)")
            check(p.owed == nil && log.isEmpty, "and is right. The song before was none of the radio's: \(log)")
            d.goes(to: 99); await p.poll()?.value; d.ends(); await p.poll()?.value
            check(log == ["listen \(p.tracks[2].title) shuffle"] && p.playing?.id == p.tracks[3].id && d.said.count == 2 && names(p) == n, "one of its songs that ends by itself was listened to, and changes nothing: \(log)")
        }

        // Next: from the song before the radio to its first song; in the radio a skip, after which it finds other songs.
        do { let (p, d) = try await begun(), n = names(p)
            check(d.said == ["start old1.wav", "start " + n[2]] && log.isEmpty, "Next starts the radio's first song at once: \(d.said)")
            p.run("play next"); try await until(p) { p.rings.finding == nil && p.playing?.id == p.tracks[3].id }
            check(d.said.last == "next" && d.said.count == 3 && log == ["skip \(p.tracks[2].title) shuffle"] && p.rings.on?.events.count == 1, "Next in the radio is the player's own, and one skip: \(d.said) \(log)")
            check(Array(names(p)[..<4]) == Array(n[..<4]) && names(p)[4..<29] != n[4..<29] && names(p).count == 31 && p.owed == p.tracks[3].id, "the songs after the one that plays are other ones, and the player gets them after it")
            check(p.rings.on?.played == p.tracks[1...3].map(\.url.path), "what was played, the oldest first")
            d.goes(to: 99.8); try await until(p) { d.said.count == 4 && p.starting == nil }
            check(d.said.last == "start " + names(p)[4] && d.has == Array(names(p)[..<29]), "at that song's end the first of them starts: \(d.said)")
        }
        // Next twice, while the player's status is late.
        do { let (p, d) = try await begun(), two = p.tracks[2...4].map { $0 }
            d.late = true
            p.run("play next"); p.run("play next"); try await until(p) { p.rings.finding == nil && d.said.count >= 4 }
            for _ in 0..<3 { await p.poll()?.value }
            check(log == ["skip \(two[0].title) shuffle", "skip \(two[1].title) shuffle"] && p.rings.current?.id == two[2].id, "two quick clicks on Next are two skips, though the status still shows the first song: \(log)")
            check(p.spot(two[2]) == 4 && p.owed == two[2].id && p.tracks.count == 32 && p.playing?.id == two[0].id, "the new songs stand below the third, which plays")
            d.late = false; await p.poll()?.value; try await rest(0.2)
            check(p.playing?.id == two[2].id && d.said == ["start old1.wav", "start " + two[0].url.lastPathComponent, "next", "next"], "and it isn't cut off: \(d.said)")
        }
        // The new songs come between two clicks: the second one starts the first of them, once the player has done what the first one said.
        do { let (p, d) = try await begun()
            p.run("play next"); try await until(p) { p.rings.finding == nil }; let to = p.tracks[4]
            p.run("play next"); try await until(p) { p.starting == nil && p.playing?.id == to.id }
            check(d.said.suffix(2) == ["next", "start " + to.url.lastPathComponent] && log.count == 2, "Next after the new songs came: \(d.said)")
        }

        // The hand-over is made ready: other songs, Stop, a pause, a jump and a song taken off the playlist meanwhile.
        do { let (p, d) = try await on(), first = p.tracks[2]
            d.goes(to: 98); await p.poll()?.value; try await rest(0.2)
            p.rings.start(.shuffle); try await until(p) { p.rings.finding == nil && p.tracks[2].id != first.id }
            d.goes(to: 99.8); try await until(p) { d.said.count == 2 && p.starting == nil }
            check(d.said.last == "start " + names(p)[2] && d.has == Array(names(p)[..<27]), "songs found meanwhile are the ones that count: \(d.said)")
        }
        do { let (p, d) = try await on(), were = open()
            d.goes(to: 98); await p.poll()?.value; try await rest(0.2); check(open() > were, "the songs are opened before the end")
            p.stop(); d.goes(to: 99.8); try await rest(0.5); try await until(p) { open() <= were }
            check(d.said == ["start old1.wav", "stop"] && !p.busy && p.rings.on != nil && open() <= were, "Stop meanwhile: nothing starts, the files are closed, and the radio stays: \(d.said)")
            p.playPause(selected: nil); try await until(p) { p.starting == nil && p.player != nil }
            check(d.said.last == "start old1.wav" && p.rings.on != nil && d.has.count == 27, "Play goes on with it")
            d.goes(to: 99); await p.poll()?.value; p.playTo(nil); try await rest(1.2)
            check(d.said.last == "stop" && d.said.count == 4 && !p.busy && p.rings.on != nil, "another output is chosen near the end: the music stops, and nothing follows: \(d.said)")
        }
        do { let (p, d) = try await on(), were = open()
            d.goes(to: 98); await p.poll()?.value; try await rest(0.2)
            p.run("play toggle"); d.goes(to: 99.9); try await rest(0.5); try await until(p) { open() <= were }
            check(d.said == ["start old1.wav", "toggle"] && p.paused && open() <= were, "a pause near the end: nothing starts: \(d.said)")
            p.run("play toggle"); try await until(p) { d.said.count == 4 && p.starting == nil }
            check(d.said.last == "start " + names(p)[2], "after it the radio does")
        }
        do { let (p, d) = try await on()
            d.goes(to: 98); await p.poll()?.value; try await rest(0.2); d.goes(to: 30); await p.poll()?.value; try await rest(1.2)
            d.goes(to: 60); await p.poll()?.value; try await rest(0.3); check(d.said.count == 1, "wound back near the end: nothing starts")
            p.remove([p.tracks[1].id]); d.goes(to: 99.8); try await until(p) { d.said.count == 2 && p.starting == nil }
            check(d.said.last == "start " + names(p)[1] && p.rings.on != nil, "also when the song that plays was taken off the playlist, the radio follows: \(d.said)")
        }
        do { let (p, d) = try await on(); try FileManager.default.removeItem(at: p.tracks[2].url)
            d.goes(to: 99.8); try await until(p) { d.said.count == 2 && p.starting == nil }
            check(d.said.last == "start " + names(p)[3] && p.message == nil, "a song whose file has gone is passed over: \(d.said)"); _ = try file(names(p)[2])
        }
        do { let (p, d) = try await begun(), n = names(p); p.remove([p.tracks[3].id])
            d.goes(to: 99.8); try await until(p) { d.said.count == 3 && p.starting == nil }; check(d.said.last == "start " + n[4] && p.owed == nil, "a song of the radio that was taken off the playlist isn't played: \(d.said)")
        }
        do { let (p, d) = try await on(); p.run("play prev"); try await until(p) { p.playing?.title == "old0" }
            d.goes(to: 99.8); await p.poll()?.value; try await rest(0.4); d.ends(); try await until(p) { p.playing?.title == "old1" }
            check(d.said == ["start old1.wav", "prev"], "after Previous the player goes on by itself up to the radio's first song: \(d.said)")
            d.goes(to: 99.8); try await until(p) { d.said.count == 3 && p.starting == nil }; check(d.said.last == "start " + names(p)[2] && log.isEmpty, "which it gets then")
        }
        // The player was faster: it plays a song of its old queue.
        do { let (p, d) = try await on(); d.ends(); try await until(p) { d.said.count == 2 && p.starting == nil }
            check(d.said.last == "start " + names(p)[2] && p.playing?.id == p.tracks[2].id && log.isEmpty, "the end was missed: the radio's first song starts at once: \(d.said)")
        }
        // A start that fails: the song goes on, and the radio is tried again at its end.
        do { let (p, d) = try await on(); d.fails = true; p.run("play next"); try await until(p) { p.starting == nil && p.message != nil }
            check(p.playing?.title == "old1" && p.owed == p.tracks[1].id && p.rings.current?.title == "old1", "Next to a song that can't be opened says so, and the old one plays on"); d.fails = false; p.message = nil
            d.goes(to: 99.8); try await until(p) { d.said.count == 3 && p.starting == nil }; check(p.playing?.id == p.tracks[2].id, "until its end")
        }

        // Few songs are left: more join them, without a new start.
        do { let (p, d) = try await begun(); p.play(row: 22); try await until(p) { p.tracks.count > 40 && p.starting == nil }
            let n = names(p); check(n.count == 54 && Array(n[52...]) == ["old2.wav", "old3.wav"] && Set(n).count == 54 && p.owed == nil && d.said.last == "start " + n[22] && log.isEmpty, "more songs join the radio, none of them twice: \(n)")
            p.play(row: 26); try await until(p) { p.starting == nil }; check(d.has.last == n[51], "a start sends them too")
        }
        do { let (p, d) = try await begun(); p.play(row: 22); try await until(p) { p.tracks.count > 40 && p.starting == nil }
            for _ in 0..<4 { d.ends(); await p.poll()?.value }; let n = names(p)
            check(p.playing?.id == p.tracks[26].id && d.said.count == 3, "the player goes on by itself as far as its queue goes")
            d.goes(to: 99.8); try await until(p) { d.said.count == 4 && p.starting == nil }; check(d.said.last == "start " + n[27] && p.rings.on != nil, "and then gets the ones that joined: \(d.said)")
        }

        // Stop Radio: its songs to come leave the playlist, which goes on below the song that plays.
        do { let (p, d) = try await begun(), first = p.tracks[2]; p.rings.stop()
            check(names(p) == ["old0.wav", "old1.wav", first.url.lastPathComponent, "old2.wav", "old3.wav"] && p.playing?.id == first.id && d.said.count == 2, "the radio is stopped, the song plays on: \(names(p))")
            d.goes(to: 99.8); try await until(p) { d.said.count == 3 && p.starting == nil }
            check(d.said.last == "start old2.wav" && d.has == names(p) && p.owed == nil, "then the playlist goes on: \(d.said)")
        }
        do { let (p, d) = try await begun(); p.rings.stop(); p.remove(Set(p.tracks[3...].map(\.id)))
            d.goes(to: 99.8); try await until(p) { !p.busy }; try await rest(0.3); check(d.said.last == "stop" && d.said.count == 3 && p.next(nil) == 2, "at the playlist's end the music stops: \(d.said)")
        }
        do { let (p, d) = try await on(); p.rings.stop(); check(p.owed == nil && names(p).count == 4, "stopped before any of its songs played: the player's queue was right all the time")
            d.goes(to: 99.8); await p.poll()?.value; try await rest(0.4); d.ends(); await p.poll()?.value; try await rest(0.2); check(d.said == ["start old1.wav"] && p.playing?.title == "old2", "and goes on without a new start: \(d.said)")
        }

        // Another song than the radio's, or a station of internet radio, ends it.
        do { let (p, d) = try await begun(); p.play(row: 28); try await until(p) { p.starting == nil }
            check(d.said.last == "start old3.wav" && p.rings.on == nil && names(p).count == 5 && p.playing?.title == "old3" && d.has == names(p), "another song ends the radio: \(names(p))")
        }
        do { let (p, _) = try await on(); p.play(Station(id: "2", name: "x", url: URL(string: "http://127.0.0.1:9/x")!)); check(p.rings.on == nil && p.tracks.count == 4, "a station does, too"); p.stop() }
        do { let (p, d) = try await begun(); p.play(row: 1); try await until(p) { p.starting == nil }; check(p.rings.on != nil && d.said.last == "start old1.wav" && log.isEmpty, "the song it started from doesn't") }

        // Without the add-on.
        do { let (p, d) = try await tuned(); p.rings.start(.calm); try await until(p) { p.rings.finding == nil }
            check(p.rings.on == nil && p.rings.note == "Suggestions add-on not installed" && p.tracks.count == 4 && d.said.count == 1, "a mood needs the add-on, and says so: \(p.rings.note ?? "-")")
            p.rings.start(.shuffle); try await until(p) { p.rings.on != nil }; let n = names(p); check(p.rings.note == nil && n.count == 29, "the library can be shuffled without it")
            p.rings.start(.energetic); try await until(p) { p.rings.finding == nil }
            check(p.rings.note != nil && p.rings.on?.mood == .shuffle && names(p) == n && p.rings.last == .energetic, "a mood that can't be had leaves the radio as it was")
            p.rings.library = { nil }; p.rings.stop(); p.rings.start(.shuffle); try await until(p) { p.rings.finding == nil }; check(p.rings.on == nil && p.rings.note == "Add music to your library first", "no library: \(p.rings.note ?? "-")")
        }
        // Nothing plays.
        do { let (p, d) = try await tuned(nil); p.rings.start(.calm); check(p.rings.note == "Play a song first, or shuffle your library" && p.rings.finding == nil, "nothing was ever played: a mood has no song to start from")
            p.rings.start(.shuffle); try await until(p) { p.starting == nil && p.player != nil }
            check(d.said == ["start " + names(p)[4]] && names(p).count == 29 && p.playing?.id == p.tracks[4].id, "but the library can be shuffled: \(d.said)")
            p.stop(); try await until(p) { d.said.count == 2 }; p.rings.start(.shuffle); p.stop(); try await until(p) { p.rings.finding == nil }; try await rest(0.2)
            check(!p.busy && d.said.filter { $0.hasPrefix("start") }.count == 1, "Stop while songs are looked for: nothing starts: \(d.said)")
        }
        // The add-on is asked for the song that plays, with what was played and skipped.
        do { let (p, _) = try await tuned(), exe = dir.appendingPathComponent("suggests"), told = dir.appendingPathComponent("told.json")
            try "#!/bin/sh\ncat > '\(told.path)'\necho '{\"version\":1,\"songs\":[\((10..<16).map { "{\"path\":\"\(library[$0].path)\"}" }.joined(separator: ","))]}'\n".write(to: exe, atomically: true, encoding: .utf8); chmod(exe.path, 0o755)
            func asked() -> [String: Any] { (try? Data(contentsOf: told)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:] }
            p.rings.addOn = { exe }; p.rings.start(.calm); try await until(p) { p.rings.on != nil }
            check(names(p) == ["old0.wav", "old1.wav"] + (10..<16).map { "s\($0).wav" } + ["old2.wav", "old3.wav"] && asked()["seed"] as? String == old[1].path && asked()["mood"] as? String == "calm" && asked()["played"] as? [String] == [old[1].path], "a mood's songs come from the add-on: \(asked())")
            p.run("play next"); try await until(p) { p.starting == nil && p.playing?.title == "s10" }; p.run("play next"); try await until(p) { p.rings.finding == nil && p.playing?.title == "s11" }
            check(asked()["played"] as? [String] == [old[1], URL(fileURLWithPath: library[10].path), URL(fileURLWithPath: library[11].path)].map(\.path) && ((asked()["feedback"] as? [[String: Any]])?.first?["event"] as? String) == "skip", "and it hears of a skip: \(asked())")
            check(names(p) == ["old0.wav", "old1.wav"] + (10..<16).map { "s\($0).wav" } + ["old2.wav", "old3.wav"], "songs that were played don't come again: \(names(p))")
        }
        do { let (p, _) = try await on()
            check(p.upNext(3).map(\.id) == p.tracks[2...4].map(\.id), "Up Next in the menu bar shows the radio's songs: \(p.upNext(3).map(\.title))")
            p.rings.stop(); check(p.upNext(3).map(\.title) == ["old2", "old3"], "and the playlist's after Stop Radio: \(p.upNext(3).map(\.title))")
        }
        // Files that are gone, or never answer
        do { let (p, _) = try await tuned()
            let some = (0..<60).map { i in MixSong(path: i % 3 == 2 ? "/gone/\(i).wav" : library[i].path, title: "\(i)", artist: "Artist \(i % 15)", album: "Album \(i)", genre: "", bpm: nil) }, by = Dictionary(uniqueKeysWithValues: some.map { ($0.path, $0.artist) })
            p.rings.library = { some }
            for _ in 0..<20 { p.rings.start(.shuffle); try await until(p) { p.rings.finding == nil }
                let a = p.tracks.compactMap { by[$0.url.path] }
                check(a.count == 25 && zip(a, a.dropFirst()).allSatisfy { $0 != $1 }, "songs that are gone leave no artist twice in a row: \(a)") }
        }
        do { let (p, _) = try await tuned(), pipe = dir.appendingPathComponent("hangs.wav"); mkfifo(pipe.path, 0o600)
            p.rings.library = { [MixSong(path: pipe.path, title: "", artist: "", album: "", genre: "", bpm: nil)] }; p.rings.start(.shuffle); try await rest(0.3); p.rings.stop()
            p.rings.library = { library }; p.rings.start(.shuffle); try await until(p) { p.rings.on != nil }
            check(p.rings.on != nil, "a file that never answers doesn't hold up the next radio")
            try FileHandle(forUpdating: pipe).close()
        }
        // What plays is never cut off, also if the window doesn't know it, or the player doesn't answer once
        do { let (p, d) = try await tuned(nil); _ = d.send([(name: "other.wav", fd: -2)].map { ($0.name, dup(2)) }, 0); await p.poll()?.value
            p.rings.start(.shuffle); try await until(p) { p.rings.on != nil && p.starting == nil }; try await rest(0.2)
            check(d.said == ["start other.wav"] && p.rings.note != nil, "a song from elsewhere plays on: \(d.said)")
        }
        do { let (p, d) = try await tuned(); p.rings.library = { Thread.sleep(forTimeInterval: 0.4); return library }
            p.ask = { _ in ["ok": false, "error": "didn't answer"] }; await p.poll()?.value; p.rings.start(.shuffle); try await rest(0.2); p.ask = { d.ask($0) }
            try await until(p) { p.rings.on != nil && p.starting == nil }; try await rest(0.2)
            check(d.said == ["start old1.wav"] && names(p).prefix(2) == ["old0.wav", "old1.wav"] && p.rings.has(p.tracks[2]), "a status that doesn't come: \(d.said)")
        }
        // Another song has begun before the first ones are found
        do { let (p, d) = try await tuned(); p.rings.library = { Thread.sleep(forTimeInterval: 0.4); return library }
            p.rings.start(.shuffle); d.goes(to: 99); await p.poll()?.value; d.ends(); await p.poll()?.value; try await until(p) { p.rings.on != nil }
            p.stop(); try await rest(0.2); p.playPause(selected: nil); try await until(p) { p.starting == nil && p.player != nil }
            check(p.rings.on != nil && p.playing?.title == "old2" && p.rings.has(p.tracks[3]), "Stop and Play after that: \(names(p))")
        }
        // Its songs are taken off, or run out while more are looked for
        do { let (p, d) = try await begun(), gone = Set(p.tracks[3...26].map(\.id)); p.remove(gone); try await until(p) { p.rings.finding == nil }
            check(p.tracks.count { p.rings.has($0) } > 5, "others come for those taken off: \(names(p))")
            d.goes(to: 99.8); try await until(p) { d.said.count == 3 && p.starting == nil }
            check(p.rings.on != nil && p.playing?.id == p.tracks[3].id && !gone.contains(p.tracks[3].id), "and play next: \(d.said)")
        }
        do { let (p, d) = try await begun(); p.rings.library = { nil }; p.remove(Set(p.tracks[4...26].map(\.id))); p.run("play next"); p.run("play next"); try await until(p) { p.starting == nil && p.rings.finding == nil && p.player != nil }
            check(p.rings.on != nil && p.playing.map { p.rings.has($0) } == true && !d.said.contains("start old2.wav"), "Next past its last song waits for more: \(d.said)")
        }
        // The last song goes on where it was (#118), in the radio too. The songs the radio starts by itself begin at their start.
        func long(_ p: Player) { for i in p.tracks.indices { p.tracks[i].seconds = 100 } }   // as long as the Deck says
        do { let (p, d) = try await begun(); long(p); let n = names(p)
            d.goes(to: 40); await p.poll()?.value; p.stop(); try await until(p) { d.said.last == "stop" }
            check(p.startsAt(p.tracks[2]) == 40, "Stop keeps the place of a song of the radio")
            p.playPause(selected: nil); try await until(p) { p.starting == nil && p.player != nil }
            check(d.said.suffix(2) == ["start " + n[2], "seek 40.0"] && p.rings.on != nil && log.isEmpty, "and Play goes on there, with the radio still on: \(d.said)")
            d.goes(to: 45); await p.poll()?.value; p.playTo(nil); try await until(p) { d.said.last == "stop" }
            p.playPause(selected: nil); try await until(p) { p.starting == nil && p.player != nil }
            check(d.said.suffix(2) == ["start " + n[2], "seek 45.0"] && p.rings.on != nil, "also after another output: \(d.said)")
            p.remove([p.tracks[3].id]); p.run("play next"); try await until(p) { p.starting == nil && p.playing?.id == p.tracks[3].id }
            check(d.said.last == "start " + n[4] && p.startsAt(p.tracks[3]) == 0, "the next song of the radio starts at its beginning: \(d.said)")
        }
        do { let (p, d) = try await on(); d.streams = true; long(p)
            d.goes(to: 98); await p.poll()?.value; try await rest(0.2)
            p.play(row: 1); try await rest(0.2)
            check(d.said == ["start old1.wav"] && p.rings.on != nil, "the song that plays, chosen again, plays on in the radio: \(d.said)")
            await p.poll()?.value; try await rest(0.2); d.goes(to: 99.8); try await until(p) { d.said.count == 2 && p.starting == nil }
            check(d.said.last == "start " + names(p)[2], "and the radio still follows at its end: \(d.said)")
        }
        do { let (p, d) = try await begun(); long(p); p.rings.stop(); p.remove(Set(p.tracks[3...].map(\.id)))
            d.goes(to: 99); await p.poll()?.value; d.goes(to: 99.8); try await until(p) { !p.busy }; try await rest(0.2)
            check(d.said.last == "stop" && p.startsAt(p.tracks[2]) == 0, "a song that ended with the playlist has no place: \(p.startsAt(p.tracks[2]))")
        }
        // A library of fewer songs than the radio asks for: no row twice, and it goes on.
        do { let (p, _) = try await tuned(), small = Array(library[..<8]); p.rings.library = { small }
            p.rings.start(.shuffle); try await until(p) { p.rings.on != nil }
            for _ in 0..<6 { p.run("play next"); try await until(p) { p.starting == nil && p.rings.finding == nil } }
            check(Set(p.tracks.map(\.id)).count == p.tracks.count && p.rings.on != nil && p.playing.map { p.rings.has($0) } == true && log.count >= 4, "a small library gives each row an id of its own, and the radio goes on: \(names(p)) \(log)")
        }
        // An output of this Mac, where no etad runs.
        do { let says = dir.appendingPathComponent("own.json"), own = dir.appendingPathComponent("own"), before = Here.shared.program
            func say(_ i: Int?, _ at: Double = 1) throws { try (#"{"ok":true,"stuck":false,"trouble":"","trouble_at":0,"volume":0.5,"exact":true,"player":"# + (i.map { #"{"state":"playing","track":"x.wav","index":\#($0),"count":27,"format":"S16","rate":44100,"position_s":\#(at),"duration_s":100.0}"# } ?? "null") + "}\n").write(to: says, atomically: true, encoding: .utf8) }
            try "#!/bin/sh\nwhile IFS= read -r l; do case \"$l\" in status) cat '\(says.path)';; *) echo '{\"ok\":true}';; esac; done\n".write(to: own, atomically: true, encoding: .utf8); chmod(own.path, 0o755)
            try say(1); Here.shared.program = own; Here.shared.choose(.init(id: "x", name: "My DAC"))
            let (p, _) = try await tuned(nil); p.ask = { _ in ["ok": false, "error": "isn't running"] }
            p.play(row: 1); try await until(p) { p.starting == nil && p.playing != nil }
            p.rings.start(.shuffle); try await until(p) { p.rings.on != nil }
            try say(2); p.run("play next"); try await until(p) { p.starting == nil && p.playing?.id == p.tracks[2].id }
            try say(3, 99); await p.poll()?.value; try say(4); await p.poll()?.value
            check(log == ["listen \(p.tracks[3].title) shuffle"] && p.rings.current?.id == p.tracks[4].id, "on this Mac's output without etad the radio follows the songs: \(log)")
            try say(nil); await p.poll()?.value
            check(p.rings.current == nil, "and knows when the music there has ended")
            p.rings.stop(); Here.shared.choose(nil); Here.shared.program = before }
        for k in ["playlist", "lastPlayed", "lastPlace"] { UserDefaults.standard.removeObject(forKey: k) }
    }
}
