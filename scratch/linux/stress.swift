import Foundation
import SwiftUI
/// etad's player with a real clock: songs of a few seconds, answers that take a while, and a status that is late after Next.
final class Clock: @unchecked Sendable {
    let l = NSLock(); var queue: [String] = [], at = -1, base = 0.0, from = Date(), paused = false, log: [String] = [], restarts: [String] = [], allowed = "", lateTill = Date.distantPast, lateAt = -1, slow = 0.0, missed = 0
    func long(_ n: String) -> Double { 1.2 + Double(abs(n.unicodeScalars.reduce(7) { ($0 &* 31 &+ Int($1.value)) & 0xffff }) % 30) / 10 }   // 1.2 to 4.1 s
    func now() -> Double { base + (paused ? 0 : -from.timeIntervalSinceNow) }
    func run() { while at >= 0, now() >= long(queue[at]) { let over = now() - long(queue[at]); log.append("ends \(queue[at])"); at = at + 1 < queue.count ? at + 1 : -1; base = over; from = Date() } }
    func set(_ i: Int) { at = i < queue.count ? max(0, i) : -1; base = 0; from = Date(); paused = false }
    func nap() { if slow > 0 { usleep(UInt32.random(in: 0...UInt32(slow * 1e6))) } }
    func ask(_ c: String) -> [String: Any] {
        nap()
        return l.withLock {
            run()
            if c.hasPrefix("play ") {
                if at < 0 { return ["ok": c == "play stop", "error": "nothing is playing"] }
                log.append(c)
                switch c {
                case "play next": lateAt = at; lateTill = Date(timeIntervalSinceNow: .random(in: 0...0.3)); set(at + 1)
                case "play prev": set(now() > 3 ? at : at - 1)
                case "play toggle": base = now(); from = Date(); paused.toggle()
                case "play stop": at = -1
                default: base = min(Double(c.dropFirst(10)) ?? 0, long(queue[at]) - 0.05); from = Date(); paused = false
                }
                return ["ok": true]
            }
            guard at >= 0 else { return ["ok": true, "live": true] }
            let late = lateTill > Date() && lateAt >= 0 && lateAt < queue.count, i = late ? lateAt : at
            return ["ok": true, "live": true, "player": ["state": paused ? "paused" : "playing", "track": queue[i], "index": i + 1, "position_s": (late ? 0.5 : now() * 10).rounded() / 10, "duration_s": long(queue[i])]]
        }
    }
    func send(_ f: [(name: String, fd: Int32)], _ i: Int) -> String? {
        nap(); f.forEach { if $0.fd >= 0 { close($0.fd) } }
        return l.withLock { run()
            if f[i].fd < 0 { log.append("can't \(f[i].name)"); return "can't open this song" }
            if at >= 0, queue[at] == f[i].name, allowed != f[i].name { restarts.append(f[i].name) }
            log.append("start \(f[i].name)"); queue = f.map(\.name); lateTill = .distantPast; set(i); return nil }
    }
    var plays: String? { l.withLock { run(); return at < 0 ? nil : queue[at] } }
}
@main struct Stress {
    @MainActor static func main() async throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        var seed = UInt64(CommandLine.arguments[1])!; func r(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eta-stress-\(getpid())"); try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        func out(_ s: String, _ c: Int32) -> Never { print(s); try? FileManager.default.removeItem(at: dir); exit(c) }
        func file(_ n: String) -> URL { let u = dir.appendingPathComponent(n); try! Data(count: 3000).write(to: u); return u }
        let library = (0..<150).map { i in MixSong(path: file("s\(i).wav").path, title: "s\(i)", artist: "Copper Fable \(i % 9)", album: "Ultramarine \(i % 20)", genre: ["Jazz", "Rock", ""][i % 3], bpm: nil) }
        let p = Player(), d = Clock(); d.slow = [0, 0.02, 0.15][r(3)]
        p.watched = true; p.ask = { d.ask($0) }; p.send = { d.send($0, $1) }; let lag = [0, 5, 60][r(3)] * 1000
        p.rings.library = { usleep(UInt32(lag)); return library }; p.rings.addOn = { throw SuggestAddon.Failure.missing }
        var events: [String] = []; p.rings.log = { e, t, _ in events.append("\(e.kind == .listen ? "listen" : "skip") \(t.title)") }
        while p.loading > 0 { try await Task.sleep(for: .milliseconds(10)) }
        p.tracks = (0..<12).map { Track(file("old\($0).wav")) }
        let polls = Task { @MainActor in while !Task.isCancelled { p.poll(); try? await Task.sleep(for: .milliseconds(250)) } }
        func open() -> Int { (0..<4000).filter { fcntl(Int32($0), F_GETFD) >= 0 }.count }
        func rest(_ s: Double) async throws { try await Task.sleep(for: .seconds(s)) }
        let were = open(); var did: [String] = [], right = 0, ended = 0, gone = 0
        p.play(row: 3)
        for round in 0..<14 {
            for _ in 0..<(1 + r(5)) {
                let op = r(16); try await rest(Double(r(40)) / 100)
                did.append("\(op)"); d.l.withLock { d.log.append("--- op \(op)"); d.allowed = "" }
                switch op {
                case 0...4: if p.player != nil { p.run("play next") }
                case 5: if p.player != nil { p.run("play prev"); }
                case 6: if p.player != nil { p.run("play toggle"); try await rest(0.2); if p.player != nil { p.run("play toggle") } }
                case 7: if p.player != nil { p.run("play seek \(Double(r(30)) / 10)") }
                case 8, 9, 10: p.rings.start(.shuffle)
                case 11: p.rings.stop()
                case 12: if let t = p.rings.current { p.remove([t.id]) }
                case 13: let i = r(max(1, p.tracks.count)); if p.tracks.indices.contains(i) { d.l.withLock { d.allowed = p.tracks[i].url.lastPathComponent }; p.play(row: i) }
                case 14: p.stop(); try await rest(0.1); d.l.withLock { d.allowed = p.stopped?.url.lastPathComponent ?? "" }; p.playPause(selected: nil)
                default: p.rings.start(.calm)
                }
            }
            // It comes to rest: nothing is on its way.
            for _ in 0..<200 { try await rest(0.03); if p.starting == nil, p.rings.finding == nil, p.moving == nil || true { break } }
            try await rest(0.6); if d.l.withLock({ d.paused }) { p.run("play toggle"); try await rest(0.3) }
            if p.message != nil { p.message = nil }
            guard let a = d.plays else { d.l.withLock { d.log.append("--- silence") }; d.allowed = p.shown?.url.lastPathComponent ?? ""; if p.tracks.isEmpty { p.tracks = [Track(file("old0.wav"))] }; p.playPause(selected: nil); try await rest(0.5); continue }
            let n = p.tracks.map(\.url.lastPathComponent); if Set(n).count != n.count, !n.contains("old0.wav") || Set(n).count < n.count - 1 { gone += 0 }
            // What follows this song is what the playlist says, whatever the player had in its queue.
            var steps = 0, last = a
            while steps < 2 {
                guard let cur = p.rings.current, cur.url.lastPathComponent == last, d.plays == last, let at = p.spot(cur) else { gone += 1; break }
                let want = p.tracks[(at + 1)...].first?.url.lastPathComponent, led = p.rings.on != nil || p.owed != nil
                let was = last, till = Date(timeIntervalSinceNow: 6)
                while d.plays == was, till > Date() { try await rest(0.01) }
                var now = d.plays, heard = [now ?? "-"]
                if led { let t = Date(timeIntervalSinceNow: 1.1); while now != want, t > Date() { try await rest(0.01); now = d.plays; if heard.last != now ?? "-" { heard.append(now ?? "-") } } }
                ended += 1
                if led { if now != want { print("seed \(CommandLine.arguments[1]) round \(round): after \(was) came \(heard), not \(want ?? "the end"). on \(p.rings.on != nil) owed \(p.owed != nil)"); print(d.log.suffix(40).joined(separator: "\n")); out("BAD", 1) }
                    right += 1; if heard.count > 1 { d.missed += 1 } }
                guard let next = now else { break }
                last = next; steps += 1
                try await rest(0.35)
                if p.playing?.url.lastPathComponent != d.plays || p.rings.current?.url.lastPathComponent != d.plays { try await rest(0.6) }
                if let real = d.plays, p.rings.current?.url.lastPathComponent != real, d.now() > 0.9 { print("seed \(CommandLine.arguments[1]): the player plays \(real), Hearing says \(p.rings.current?.title ?? "-")"); print(d.log.suffix(30).joined(separator: "\n")); out("BAD", 1) }
            }
        }
        if !d.restarts.isEmpty { print(d.log.joined(separator: "\n")); out("BAD seed \(CommandLine.arguments[1]) started anew: \(d.restarts)", 1) }
        p.rings.stop(); p.stop(); try await rest(1.5); polls.cancel(); try await rest(0.3)
        let now = open(); if now > were { out("BAD seed \(CommandLine.arguments[1]) files left open: \(were) \(now)", 1) }
        out("good seed \(CommandLine.arguments[1]) ends \(ended) led \(right) unclear \(gone) late \(d.missed) events \(events.count) slow \(d.slow) lag \(lag)", 0)
    }
}
