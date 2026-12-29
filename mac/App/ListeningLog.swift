// The listening log: which songs were played on this Mac, when and for how long. It stays on this Mac, in one small file. SPDX-License-Identifier: MIT
//
// More has its Pause and Clear. For what a menu shows, ask `ListeningLog.shared.stats(for:)`: nil means show nothing.
import AppKit
import Combine
import SwiftUI

/// One song played: a line of the file.
struct Play: Codable, Equatable {
    var key, title, artist, album: String, start: Date, seconds: Double

    /// The same song after a restart, and as another file with the same tags. Without an artist and an album, a title such as "Track 01" is anyone's: then it is the file's.
    static func key(title: String, artist: String, album: String, path: String) -> String {
        artist.isEmpty && album.isEmpty ? path : [artist, album, title].joined(separator: "\u{1f}").lowercased()
    }
}

struct ListeningStats: Equatable {
    var plays: Int            // of the song asked about, the one that plays now included
    var today: TimeInterval   // seconds listened today, all songs
}

@MainActor final class ListeningLog: ObservableObject {
    static let shared = ListeningLog(URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/ETA Player/listening.jsonl"))
    @Published private(set) var paused: Bool
    private(set) var plays: [Play]
    private var now: (play: Play, at: Double?, seen: Date, listed: Bool)?   // listed: it is the last of `plays`
    private var saved: Play?
    private let file: URL, settings: UserDefaults
    private var follow: AnyCancellable?

    // ponytail: the whole file is read once, at the start, and stays in memory: about 250 bytes a play. Add up old years if it ever gets slow
    init(_ file: URL, settings: UserDefaults = .standard) {
        (self.file, self.settings, paused) = (file, settings, settings.bool(forKey: "listeningLogPaused"))
        plays = Self.read(file)
    }

    /// Nil while the log is paused or has nothing in it.
    func stats(forKey key: String?, on day: Date = .now) -> ListeningStats? {
        guard !paused, !plays.isEmpty else { return nil }
        // ponytail: a song that plays over midnight counts for the day it began
        let from = Calendar.current.startOfDay(for: day)
        return ListeningStats(plays: plays.count { $0.key == key }, today: plays.reduce(0) { $0 + ($1.start >= from ? $1.seconds : 0) })
    }

    /// Stops recording. What is there stays.
    func pause(_ on: Bool) {
        guard on != paused else { return }
        save()
        now?.at = nil   // what plays meanwhile isn't counted
        paused = on
        settings.set(on, forKey: "listeningLogPaused")
    }

    /// Deletes what is recorded. False if the file is still there: then nothing was cleared.
    func clear() -> Bool {
        do { try FileManager.default.removeItem(at: file) } catch CocoaError.fileNoSuchFile {} catch { return false }
        (plays, now, saved) = ([], nil, nil)
        return true
    }

    /// What plays now, about once a second. Nil: nothing does, or it is paused. A song is a play once 30 seconds of it were heard, or half of a shorter one.
    func hear(_ song: Play?, at: Double = 0, of long: Double = 0, time: Date = .now) {
        guard !paused else { return }
        guard let song else { return save() }
        if let n = now, n.play.key == song.key, !(at < 3 && (n.at ?? 0) >= 3) {   // not begun again
            let step = at - (n.at ?? at)
            if step > 0, step < time.timeIntervalSince(n.seen) + 2 { now!.play.seconds += step }   // more is a jump in the song
            (now!.at, now!.seen) = (at, time)
        } else {
            save()
            now = (song, at, time, false)
        }
        guard let n = now else { return }
        if n.listed { plays[plays.count - 1] = n.play }
        else if n.play.seconds >= (long > 0 ? min(30, long / 2) : 30) { plays.append(n.play); now!.listed = true; save() }
    }

    /// One line more. A play that went on after it was saved has several: the last one counts.
    private func save() {
        guard let n = now, n.listed, n.play != saved else { return }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let fd = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            let f = FileHandle(fileDescriptor: fd, closeOnDealloc: true), coder = JSONEncoder()
            coder.dateEncodingStrategy = .iso8601
            try f.write(contentsOf: Data("\n".utf8) + coder.encode(n.play))   // the line's end comes first: a line that was cut off spoils no other
            saved = n.play
        } catch { NSLog("ETA Player: the listening log can't be written (%@)", "\((error as NSError).domain) \((error as NSError).code)") }
    }

    private static func read(_ file: URL) -> [Play] {
        let coder = JSONDecoder()
        coder.dateDecodingStrategy = .iso8601
        return ((try? Data(contentsOf: file)) ?? Data()).split(separator: UInt8(ascii: "\n")).reduce(into: []) { all, line in
            guard let p = try? coder.decode(Play.self, from: line) else { return }
            if let l = all.last, l.key == p.key, l.start == p.start { all[all.count - 1] = p } else { all.append(p) }
        }
    }
}

// MARK: - In ETA Player

extension Play {
    init(_ t: Track) {
        self.init(key: Self.key(title: t.title, artist: t.artist, album: t.album, path: t.url.path), title: t.title, artist: t.artist, album: t.album, start: .now, seconds: 0)
    }
}

extension ListeningLog {
    /// For the menu bar. Nil: show no stats (the log is paused, or empty).
    func stats(for track: Track?) -> ListeningStats? { stats(forKey: track.map { Play($0).key }) }

    /// Radio isn't recorded: a station isn't a song.
    func follow(_ p: Player) {
        follow = p.$status.receive(on: DispatchQueue.main).sink { [weak self, weak p] _ in   // the queue, as it also runs while a menu is open and while the app quits
            MainActor.assumeIsolated {
                let pl = p?.player, t = p?.playing
                self?.hear(pl?["state"] as? String == "playing" && t?.station == nil ? t.map { Play($0) } : nil, at: pl?["position_s"] as? Double ?? 0, of: pl?["duration_s"] as? Double ?? 0)
            }
        }
    }
}

/// In More.
struct ListeningLogMenu: View {
    @ObservedObject private var log = ListeningLog.shared

    var body: some View {
        Menu("Listening Log") {
            Toggle("Pause", isOn: Binding { log.paused } set: { log.pause($0) })
            Button("Clear…") { clear() }
        }
    }

    private func clear() {
        let a = NSAlert()
        a.messageText = "Clear the listening log?"
        a.informativeText = "This deletes the list of songs you played, which is only on this Mac. Your music stays as it is."
        a.addButton(withTitle: "Clear")
        a.addButton(withTitle: "Cancel")
        a.buttons[0].hasDestructiveAction = true
        guard a.runModal() == .alertFirstButtonReturn else { return }
        if !log.clear() { Player.shared.message = "The listening log couldn't be deleted." }
    }
}
