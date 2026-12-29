// The suggestions add-on: finds it, asks it for songs that go with one. SPDX-License-Identifier: MIT
//
// It is run as `eta-suggest radio` for each question, and gets one JSON object on stdin, then the end of input:
//   {"version":1,"seed":"/...","mood":"calm|balanced|energetic","count":25,"played":["/...",...],
//    "feedback":[{"path":"/...","event":"skip","played_s":3},{"path":"/...","event":"listen"}]}
// Paths of library songs are as in library.json, byte for byte. `played`: passed over, played, then queued in this radio; the last one is the song before its first answer.
// It answers with {"version":1,"songs":[{"path":"/..."},...]} in the order to play them, maybe fewer than `count`, and exits with 0.
// Without an answer: 2 bad request, 3 the library can't be read, 4 nothing to play. Any other code: it crashed.
import Foundation

enum SuggestAddon {
    enum Failure: Error, Equatable {
        case missing, unsigned, version, library, nothing, failed
        var said: String {
            switch self {
            case .missing: "Suggestions add-on not installed"
            case .unsigned: "The suggestions add-on isn't signed by ETA"
            case .version: "The suggestions add-on needs an update"
            case .library: "Add music to your library first"
            case .nothing: "No suggestions for this song"
            case .failed: "No suggestions right now"
            }
        }
    }

    struct Request: Sendable {
        var seed: String, mood: String, count: Int, played: [String], feedback: [RadioEvent]

        var json: Data {
            struct Event: Encodable { let path, event: String, played_s: Double? }
            struct Whole: Encodable { let version = 1, seed, mood: String, count: Int, played: [String], feedback: [Event] }
            let events = feedback.map { e in if case .skip(let s) = e.kind { Event(path: e.path, event: "skip", played_s: s) } else { Event(path: e.path, event: "listen", played_s: nil) } }
            let coder = JSONEncoder()
            coder.outputFormatting = .withoutEscapingSlashes
            return try! coder.encode(Whole(seed: seed, mood: mood, count: count, played: played, feedback: events))
        }
    }

    /// ETA_SUGGEST_BIN if it is set, else the one in the add-ons' folder. Either only if it is trusted: it runs with the player's permission to read the music.
    static func find(_ env: [String: String] = ProcessInfo.processInfo.environment, folder: URL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/ETA/Add-ons"), trusted: (URL) -> Bool) throws -> URL {
        let exe = env["ETA_SUGGEST_BIN"].map { URL(fileURLWithPath: $0) } ?? folder.appendingPathComponent("eta-suggest")
        guard FileManager.default.isExecutableFile(atPath: exe.path) else { throw Failure.missing }
        guard trusted(exe) else { throw Failure.unsigned }
        return exe
    }

    static func paths(_ answer: Data) throws -> [String] {
        guard let o = try? JSONSerialization.jsonObject(with: answer) as? [String: Any] else { throw Failure.failed }
        guard o["version"] as? Int == 1 else { throw Failure.version }
        guard let songs = o["songs"] as? [Any] else { throw Failure.failed }
        var seen: Set<String> = []
        return songs.compactMap { ($0 as? [String: Any])?["path"] as? String }.filter { $0.hasPrefix("/") && seen.insert($0).inserted }
    }

    /// Blocks until it has answered, at most `limit` seconds: never on the main thread. At least one song.
    static func ask(_ exe: URL, _ r: Request, limit: Double = 20) throws -> [String] {
        let end = DispatchTime.now() + limit, p = Process(), orders = Pipe(), answers = Pipe(), over = DispatchSemaphore(value: 0)
        p.executableURL = exe; p.arguments = ["radio"]
        p.standardInput = orders; p.standardOutput = answers; p.standardError = FileHandle.nullDevice
        p.terminationHandler = { _ in over.signal() }
        let to = orders.fileHandleForWriting, from = answers.fileHandleForReading
        #if canImport(Darwin)
        _ = fcntl(to.fileDescriptor, F_SETNOSIGPIPE, 1)   // it may end before it has read everything
        #endif
        do { try p.run() } catch { throw Failure.failed }
        defer {
            if p.isRunning {   // with what it started, if it has a group of its own
                let pid = p.processIdentifier
                kill(getpgid(pid) == pid ? -pid : pid, SIGKILL)
                _ = over.wait(timeout: .now() + 1)
            }
        }
        // Both ways in turns, as each side may wait for the other; and no longer than `limit`, even if something it started keeps the pipes open.
        _ = fcntl(to.fileDescriptor, F_SETFL, fcntl(to.fileDescriptor, F_GETFL) | O_NONBLOCK)
        let order = [UInt8](r.json)
        var sent = 0, got = Data(), buf = [UInt8](repeating: 0, count: 1 << 16), writing = true
        while true {
            let now = DispatchTime.now()
            guard now < end else { throw Failure.failed }
            var f = [pollfd(fd: writing ? to.fileDescriptor : -1, events: Int16(POLLOUT), revents: 0), pollfd(fd: from.fileDescriptor, events: Int16(POLLIN), revents: 0)]
            guard poll(&f, 2, Int32(clamping: (end.uptimeNanoseconds - now.uptimeNanoseconds) / 1_000_000 + 1)) > 0 else { continue }
            if f[0].revents != 0 {
                let n = order[sent...].withUnsafeBytes { write(to.fileDescriptor, $0.baseAddress, $0.count) }
                if n > 0 { sent += n }
                if sent == order.count || n < 0 && errno != EAGAIN && errno != EINTR { try? to.close(); writing = false }
            }
            if f[1].revents != 0 {
                let n = read(from.fileDescriptor, &buf, buf.count)
                if n == 0 { break }
                if n < 0 { if errno == EINTR { continue }; throw Failure.failed }
                got.append(contentsOf: buf[..<n])
                if got.count > 4 << 20 { throw Failure.failed }
            }
        }
        if writing { try? to.close() }
        guard over.wait(timeout: end) == .success else { throw Failure.failed }
        switch (p.terminationReason, p.terminationStatus) {   // a signal has numbers, too
        case (.exit, 0): break
        case (.exit, 3): throw Failure.library
        case (.exit, 4): throw Failure.nothing
        default: throw Failure.failed
        }
        let not = Set(r.played + [r.seed]), new = try paths(got).filter { !not.contains($0) }.prefix(r.count)
        if new.isEmpty { throw Failure.nothing }
        return Array(new)
    }
}
