// SPDX-License-Identifier: MIT
// What the widget shows, and when ETA Player has to tell it. Run by mac/App/build.mk (test-app).
import Foundation

@main struct WidgetTest {
    static func main() {
        func check(_ ok: Bool, _ what: String) { print(ok ? "ok  " : "FAIL", what); if !ok { exit(1) } }
        let c = Coming(songs: [.init(file: "a.flac", title: "A", seconds: 100, cover: 0), .init(file: "b.flac", title: "B", seconds: 200, cover: 0), .init(file: "c.flac", title: "C", seconds: 50, cover: 7)],
                       covers: [.init(picture: Data([1]), hue: 0.1)])
        let t = Date(timeIntervalSince1970: 1000)
        func status(_ track: String?, at: Double = 0, _ state: String = "playing", of: Double = 100, link: String = "STREAMING") -> [String: Any] {
            var s: [String: Any] = ["ok": true, "paired": true, "state": link, "receiver": "Room", "rx": ["output_running": true]]
            if let track { s["player"] = ["track": track, "state": state, "position_s": at, "duration_s": of] as [String: Any] }
            return s
        }
        let a = Moment.all(status("a.flac", at: 40), c, now: t)
        check(a.map { $0.song!.title } == ["A", "B", "C"], "the song and the ones after it")
        check(a.map { $0.date.timeIntervalSince(t) } == [0, 60, 260], "each from when it starts")
        check(a[1].cover != nil && a[2].cover == nil, "a cover that isn't there is none")
        check(a[0].tell.kind == .good && a[0].receiver == "Room", "the receiver")
        check(Moment.all(status("a.flac", at: 40, "paused"), c, now: t).count == 1, "paused: nothing follows")
        check(Moment.all(status("x.y.flac"), c, now: t)[0].song?.title == "x.y", "a song nobody named: its file")
        check(Moment.all(status(nil), c, now: t)[0].song == nil, "nothing plays")
        check(Moment.all(["ok": false], Coming())[0].tell.lost, "etad isn't there")
        func now(_ s: [String: Any], _ after: Double) -> Moment { Moment.all(s, c, now: t + after)[0] }
        check(now(status("b.flac", at: 11, of: 200), 70).follows(a[1]), "the next song by itself: the widget has it already")
        check(!now(status("b.flac", at: 30, of: 200), 70).follows(a[1]), "a jump in it")
        check(!now(status("b.flac", at: 10, "paused", of: 200), 70).follows(a[1]), "a pause")
        check(!now(status("b.flac", at: 10, of: 200, link: "FAULT"), 70).follows(a[1]), "a receiver that is gone")
        check(!now(status("c.flac", at: 0, of: 50), 70).follows(a[1]), "another song")

        // This Mac's own output: etad says that nothing plays, so what ETA Player has written counts.
        var o = c; o.own = .init("My DAC", status("a.flac", at: 40)["player"] as? [String: Any]); o.own?.date = t
        o = try! JSONDecoder().decode(Coming.self, from: JSONEncoder().encode(o))
        let own = Moment.all(status(nil, link: "FAULT"), o, now: t + 10)
        check(own.map { $0.song?.title } == ["A", "B", "C"] && own[0].own && own[0].playing && own[0].start == t - 40, "an output of this Mac: its song, where it is by now")
        check(own[0].receiver == "My DAC" && own[0].tell.kind == .good && !own[0].tell.lost, "with its name, whatever the receiver does")
        check(Moment.all(status(nil), o, now: t + 70).map { $0.song?.title } == ["B", "C"], "read a while later: the song that has come since")
        o.own?.playing = false
        check(Moment.all(status(nil), o, now: t + 900).first?.song?.title == "A", "paused, it stays")
        o.own = .init("Room", status("a.flac", at: 40)["player"] as? [String: Any]); o.own?.date = t
        check(!Moment.all(status(nil), o, now: t)[0].follows(a[0]), "the same song through a receiver of that name isn't the same: it has buttons")
        check(Coming.Own("My DAC", nil) == nil, "nothing plays there: etad is asked")
        check((try? JSONDecoder().decode(Coming.self, from: Data(#"{"songs":[],"covers":[]}"#.utf8)))?.own == nil, "a file of an older ETA Player")
    }
}
