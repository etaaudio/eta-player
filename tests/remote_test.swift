// SPDX-License-Identifier: MIT
// The iPhone remote's connection, on this Mac alone: only the scanned key gets in, and what a phone may say is a short list.
import Foundation
import Network

@main @MainActor struct RemoteTest {
    static var failed = 0, macs: [Wire<Press>] = [], pressed: [Press] = [], ready = 0
    static func check(_ ok: Bool, _ what: String) { print(ok ? "ok   \(what)" : "FAIL \(what)"); if !ok { failed += 1 } }
    static func until(_ s: Double, _ done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(s)
        while !done() && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return done()
    }

    static func main() throws {
        let key = Link.newKey(), other = Link.newKey()
        check(Link.key(Link.url(key)) == key, "the code gives the key back")
        check(Link.key(URL(string: "etaremote://pair?key=" + String(repeating: "zz", count: 32))!) == nil && Link.key(URL(string: "https://pair?key=" + String(repeating: "00", count: 32))!) == nil
              && Link.key(URL(string: "etaremote://pair?key=00")!) == nil, "other codes are refused")
        check(Link.name(key) != Link.name(other) && !Link.name(key).contains(Link.url(key).query!.suffix(8)), "the announced name is the key's own and doesn't show it")

        // What rings the bell for a sleeping phone, and what doesn't.
        let was = Now(files: Playing(playing: true, title: "A", at: 10, of: 200, cover: "f1"))
        func then(_ change: (inout Playing) -> Void) -> Bool { var n = was; change(&n.files); return n.news(since: was, after: 1) }
        check(!then { $0.at = 11 }, "the clock running on is no news")
        check(then { $0.title = "B"; $0.at = 0 } && then { $0.playing = false; $0.at = 11 } && then { $0.at = 90 } && then { $0 = Playing() }, "another song, pause, a jump and stop are")
        check(Link.service(key) == Link.service(key) && Link.service(key) != Link.service(other), "the Bluetooth name is the key's own")

        let list = (0..<20_000).map { "Song \($0)" }, packed = Shelved.pack(list)!
        check(Shelved.open(packed.data) == list && Shelved.pack(list)!.version == packed.version && Shelved.pack(list + ["one more"])!.version != packed.version, "a library arrives as it was sent, and only a changed one is another version")
        check((Shelved.open(Data([1, 2, 3])) as [String]?) == nil, "a damaged one is left alone")

        // A remote puts the albums together as the Mac does, though it gets no small covers.
        let cd = SoundFormat(kind: "FLAC", rate: 44100, bits: 16)
        func folder(_ dir: String, _ album: String, _ songs: [String], _ artist: String, hue: Double, picture: Int, longer: Double = 0) -> Album {
            let s = songs.enumerated().map { LibrarySong(path: "/m/\(dir)/\($1).flac", changed: 0, title: $1, artist: artist, album: album, track: $0 + 1, seconds: Double(200 + $0) + longer, format: cd) }
            return Album(id: s[0].albumID, songs: s, look: Look(hue: hue, light: 0.5, small: Data((0..<432).map { UInt8(($0 * picture * 37 + picture * 90) % 200) })))
        }
        let parts = [folder("A", "Blue", ["One", "Two"], "Ann", hue: 0.1, picture: 1), folder("B", "Blue", ["One", "Two", "Three"], "Ann", hue: 0.11, picture: 2),   // one tag, two covers
                     folder("C", "Red", ["X", "Y", "Z"], "Bob", hue: 0.2, picture: 3), folder("D", "Red [2009 Mono Remaster]", ["X", "Y", "Z"], "Bob", hue: 0.3, picture: 4, longer: 4),   // two editions
                     folder("Unsorted/Loose songs/1", "", ["Alone"], "Cat", hue: 0.4, picture: 5), folder("Unsorted/Loose songs/2", "", ["Other"], "Cat", hue: 0.5, picture: 6), folder("Unsorted/Loose songs/3", "", ["Last"], "Dan", hue: 0.6, picture: 7),
                     folder("Unsorted/Missing tags/4", "", ["X"], "Bob", hue: 0.7, picture: 8)]   // stands behind the one in "Red"
        func row(_ a: [Album]) -> [[String]] { Album.together(a).albums.map { [$0.title] + $0.songs.map(\.path) }.sorted { $0[0] < $1[0] } }
        let sent = Shelf(parts: parts), there = row(Album.gather(sent.songs, looks: sent.looks)), here = row(parts)
        check(here.map { $0[0] } == ["Blue", "Red", "Singles"] && here[2].count == 4, "one album for each tag, editions as one, and loose songs in Singles: \(here.map { "\($0[0]) \($0.count - 1)" })")
        check(there == here, "and the same on the remote: \(there.map { "\($0[0]) \($0.count - 1)" })")
        check(sent.looks.values.allSatisfy { $0.small == nil } && sent.looks[parts[5].id]?.hue == 0.5 && sent.looks[parts[0].id] == sent.looks[parts[1].id], "each loose song keeps its own color, an album has one")

        let p = Link.parameters(key)
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let l = try NWListener(using: p)
        l.newConnectionHandler = { c in MainActor.assumeIsolated {
            let w = Wire<Press>(c, most: 1 << 12)
            w.got = { pressed.append($0) }
            w.state = { if $0 == .ready { ready += 1; w.send(News(now: Now(files: Playing(playing: true, title: "Lied – ü")), cover: "f1", picture: Data(repeating: 7, count: 300_000))) } }
            macs.append(w); w.start()
        } }
        l.start(queue: .main)
        guard until(5, { l.port.map { $0.rawValue > 0 } ?? false }) else { print("FAIL no listener"); exit(1) }
        func phone(_ q: NWParameters) -> (Wire<News>, () -> [News], () -> NWConnection.State) {
            let w = Wire<News>(NWConnection(host: "127.0.0.1", port: l.port!, using: q), most: 1 << 25)
            var n: [News] = [], s = NWConnection.State.setup
            w.got = { n.append($0) }; w.state = { s = $0 }; w.start()
            return (w, { n }, { s })
        }

        let (a, news, _) = phone(Link.parameters(key))
        check(until(5) { news().count == 1 } && news()[0].now?.files.title == "Lied – ü" && news()[0].picture?.count == 300_000, "a phone with the key hears what plays, cover too")
        a.send(Press(key: .seek, source: .music, at: 61.5))
        check(until(5) { pressed.count == 1 } && pressed[0].key == .seek && pressed[0].source == .music && pressed[0].at == 61.5, "its button arrives")
        a.send(Press(key: .pick, at: 3, id: "AB12", song: "CD34"))
        check(until(5) { pressed.count == 2 } && pressed[1].key == .pick && pressed[1].id == "AB12" && pressed[1].song == "CD34" && pressed[1].at == 3, "a song of a playlist too")
        pressed.removeLast()
        macs[0].send(News(lists: [MusicList(id: "AB12", name: "Mine", all: false)], list: "AB12", tracks: [Song(id: "CD34", title: "T", artist: "A", format: "B", seconds: 1, playable: true)]))
        check(until(5) { news().count == 2 } && news()[1].lists?.first?.name == "Mine" && news()[1].tracks?.first?.id == "CD34" && news()[1].now == nil, "and the playlists arrive")
        for bad in ["{\"key\":\"unpair\",\"source\":\"files\"}\n", "{\"key\":\"play\",\"source\":\"/etc/passwd\"}\n", "not json\n"] { a.c.send(content: Data(bad.utf8), completion: .idempotent) }
        a.send(Press(key: .next))
        check(until(5) { pressed.count >= 2 } && pressed.count == 2 && pressed[1].key == .next, "anything not on the list does nothing")

        let (b, bn, bs) = phone(Link.parameters(other))
        _ = until(3) { if case .failed = bs() { return true }; if case .waiting = bs() { return true }; return bs() == .ready }
        check(bs() != .ready && bn().isEmpty && ready == 1, "a phone with another key gets nothing")
        let (d, dn, _) = phone(.tcp)
        d.c.send(content: Data("{\"key\":\"play\",\"source\":\"files\"}\n".utf8), completion: .idempotent)
        _ = until(1.5) { !dn().isEmpty }
        check(dn().isEmpty && pressed.count == 2 && ready == 1, "without encryption: nothing")

        a.c.send(content: Data(repeating: 65, count: 100_000), completion: .idempotent)
        check(until(5) { macs[0].c.state == .cancelled }, "an endless line ends the connection")
        b.c.cancel(); d.c.cancel(); l.cancel()
        print(failed == 0 ? "remote_test: all passed" : "remote_test: \(failed) FAILED")
        exit(failed == 0 ? 0 : 1)
    }
}
