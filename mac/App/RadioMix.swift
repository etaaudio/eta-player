// The radio from a song, without the player: what it learns from skips, and the shuffle that needs no add-on. SPDX-License-Identifier: MIT
import Foundation

enum Mood: String, CaseIterable, Codable, Sendable {
    case calm, balanced, energetic, shuffle
    var title: String { self == .shuffle ? "Shuffle library" : rawValue.capitalized }
    /// What the add-on knows it as; nil: it isn't needed.
    var engine: String? { self == .shuffle ? nil : rawValue }
}

/// What became of a song.
struct RadioEvent: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case skip(played: Double), listen }   // played: seconds
    let path: String, kind: Kind
}

struct MixSong: Equatable, Sendable {
    var path, title, artist, album, genre: String, bpm: Double?

    /// The same artist or the same album. No name is never the same as another.
    func near(_ o: MixSong) -> Bool { Self.near(artist, o.artist) || Self.near(album, o.album) }
    static func near(_ a: String, _ b: String) -> Bool { !a.isEmpty && a.lowercased() == b.lowercased() }
}

// MARK: - The library's songs, from the file that MusicLibrary writes (`Columns` in eta-library/Library.swift)

enum MixLibrary {
    private struct Columns: Decodable { let version: Int?, folders, path, title, artist, album, genre: [String], bpm: [Double?] }

    /// Nil if there is none, or it is damaged or of another version. Without the songs of folders that were removed.
    static func read(_ file: URL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/ETA Library/library.json")) -> [MixSong]? {
        guard let d = try? Data(contentsOf: file), let c = try? JSONDecoder().decode(Columns.self, from: d), c.version == 2,
              [c.title.count, c.artist.count, c.album.count, c.genre.count, c.bpm.count].allSatisfy({ $0 == c.path.count }) else { return nil }
        let roots = c.folders.map { $0.hasSuffix("/") ? $0 : $0 + "/" }
        var seen: Set<String> = []
        return c.path.indices.compactMap { i in
            guard roots.contains(where: c.path[i].hasPrefix), seen.insert(c.path[i]).inserted else { return nil }
            return MixSong(path: c.path[i], title: c.title[i], artist: c.artist[i], album: c.album[i], genre: c.genre[i], bpm: c.bpm[i].flatMap { $0 > 0 ? $0 : nil })
        }
    }
}

// MARK: - Skips

/// What the events of a session say about genres and tempos. Never enough to silence one.
struct Taste: Sendable {
    private var genres: [String: Double] = [:], bands: [Int: Double] = [:]   // penalties, 0 to 0.6

    init(_ events: [RadioEvent], in songs: [String: MixSong]) {
        var row = 0.0
        for e in events {
            let genre = songs[e.path].flatMap(Self.genre), band = songs[e.path].flatMap(Self.band)
            switch e.kind {
            case .skip(let played):
                let more = 0.25 * Self.strength(played) * min(2, 1 + 0.5 * row)
                row += 1
                if let genre { genres[genre] = min(0.6, genres[genre, default: 0] + more) }
                if let band { bands[band] = min(0.6, bands[band, default: 0] + more) }
            case .listen:
                row = 0
                if let genre { genres[genre]? /= 2 }
                if let band { bands[band]? /= 2 }
            }
        }
    }

    func weight(_ s: MixSong) -> Double {
        if genres.isEmpty && bands.isEmpty { return 1 }
        return max(0.2, (1 - (Self.genre(s).flatMap { genres[$0] } ?? 0)) * (1 - (Self.band(s).flatMap { bands[$0] } ?? 0)))
    }

    /// Skipped at once: 1. After half a minute it says little about the song.
    static func strength(_ played: Double) -> Double { played <= 5 ? 1 : played >= 30 ? 0.1 : 1 - 0.9 * (played - 5) / 25 }

    /// Of "Jazz; Fusion" the first.
    private static func genre(_ s: MixSong) -> String? { s.genre.split(separator: ";").lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }?.lowercased() }
    /// The bands of the library's filter (Albums.swift).
    private static func band(_ s: MixSong) -> Int? { s.bpm.map { $0 < 90 ? 0 : $0 <= 120 ? 1 : $0 <= 150 ? 2 : 3 } }
}

// MARK: - Shuffle

enum Shuffle {
    /// `n` songs of the whole library by chance, those skipped before less often. Two in a row are never of the same artist or album, and none comes again
    /// before all others were heard, as long as the library is large enough for that.
    static func pick<R: RandomNumberGenerator>(_ n: Int, from songs: [MixSong], after: MixSong?, used: Set<String>, taste: Taste, using rng: inout R) -> [MixSong] {
        var names: [String: Int] = [:]   // numbers are compared faster; 0: no name, which is never the same as another
        func number(_ s: String) -> Int {
            if s.isEmpty { return 0 }
            let new = names.count + 1
            return { if $0 == nil { $0 = new }; return $0! }(&names[s.lowercased()])
        }
        let artist = songs.map { number($0.artist) }, album = songs.map { number($0.album) }, weight = songs.map(taste.weight)
        var times = songs.map { used.contains($0.path) ? 1 : 0 }   // how often each was heard
        var last = after.flatMap { a in songs.firstIndex { $0.path == a.path } }, by = after.map { number($0.artist) } ?? 0, on = after.map { number($0.album) } ?? 0
        if let last { times[last] = 1 }

        func next() -> Int? {
            for loose in 0...2 {   // if there is no other: 1: the same album, 2: also the same artist
                func fits(_ i: Int) -> Bool { i != last && (loose > 0 || on == 0 || album[i] != on) && (loose > 1 || by == 0 || artist[i] != by) }
                var least = Int.max, sum = 0.0, found: Int?
                for i in times.indices where times[i] <= least && fits(i) {
                    if times[i] < least { least = times[i]; sum = 0 }
                    sum += weight[i]
                }
                if sum == 0 { continue }
                var at = Double.random(in: 0..<sum, using: &rng)
                for i in times.indices where times[i] == least && fits(i) {
                    found = i; at -= weight[i]
                    if at < 0 { break }
                }
                return found
            }
            return nil
        }
        var out: [MixSong] = []
        while out.count < n, let i = next() {
            out.append(songs[i]); times[i] += 1
            (last, by, on) = (i, artist[i], album[i])
        }
        return out
    }
}

// MARK: - Skipped or listened to

/// Which song plays now, and what became of the one before.
struct Hearing<ID: Hashable> {
    private(set) var id: ID?
    private var at = 0.0, of = 0.0, playing = false, seen = Date.distantPast   // as of the last status
    private var left: Set<ID> = []   // songs that Next was pressed for: a status that is late still shows them
    private var jumped = false

    init() {}

    /// A status, about once a second. The outcome of the song before, if this shows another one.
    mutating func status(_ id: ID?, at: Double, of: Double, playing: Bool, now: Date) -> (ID, RadioEvent.Kind)? {
        if let id, left.contains(id) { return nil }
        var out: (ID, RadioEvent.Kind)?
        if id != self.id {
            if let old = self.id, !jumped, ended(self.at) { out = (old, .listen) }
            jumped = false
        } else if at < self.at { jumped = false }   // Previous only went to its beginning
        if id != nil { left = [] }
        (self.id, self.at, self.of, self.playing, seen) = (id, at, of, playing, now)
        return out
    }

    /// Next was pressed: the outcome of the song that played, and `to` counts as playing from now, before any status says so.
    mutating func next(to: ID?, now: Date) -> (ID, RadioEvent.Kind)? {
        let played = at + (playing ? max(0, now.timeIntervalSince(seen)) : 0)
        var out: (ID, RadioEvent.Kind)?
        if let id {
            if !jumped { out = (id, ended(played) ? .listen : .skip(played: played)) }
            left.insert(id)
        }
        if let to { left.remove(to) }
        (id, at, of, playing, seen, jumped) = (to, 0, 0, true, now, false)
        return out
    }

    /// Previous or a jump by the user: the next change is neither a skip nor a listen.
    mutating func back() { jumped = true; left = [] }

    private func ended(_ at: Double) -> Bool { of > 0 && (at >= of - 3 || at > 0.9 * of) }
}

// MARK: - The log

/// Skips and listens, in the listening log's file: its Pause and Clear are for these, too. It passes over lines without `key` and `start`, so these have neither.
enum RadioLog {
    private struct Line: Encodable { let radio, path, title, artist, album: String, mood: Mood, time: Date, seconds: Double? }

    static func write(_ e: RadioEvent, title: String, artist: String, album: String, mood: Mood, at: Date = .now,
                      file: URL = URL(fileURLWithPath: NSHomeDirectory() + "/Library/Application Support/ETA Player/listening.jsonl"), settings: UserDefaults = .standard) {
        if settings.bool(forKey: "listeningLogPaused") { return }
        var played: Double?
        if case .skip(let s) = e.kind { played = s }
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            let fd = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o600)   // anew each time: Clear deletes the file
            guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
            let coder = JSONEncoder()
            coder.dateEncodingStrategy = .iso8601; coder.outputFormatting = .withoutEscapingSlashes
            let line = Line(radio: played == nil ? "listen" : "skip", path: e.path, title: title, artist: artist, album: album, mood: mood, time: at, seconds: played)
            try FileHandle(fileDescriptor: fd, closeOnDealloc: true).write(contentsOf: Data("\n".utf8) + coder.encode(line))   // the line's end comes first: a line that was cut off spoils no other
        } catch { NSLog("ETA Player: the radio's skips can't be logged (%@)", "\((error as NSError).domain) \((error as NSError).code)") }
    }
}
