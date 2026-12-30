// The list that ETA makes: what was played, what plays, then what comes: first what the listener chose, whole and in order, then ETA's own choices. Nobody edits it. SPDX-License-Identifier: MIT
//
// etad can't add to its queue, and a new one starts its song from the beginning. So the player never gets a song that may still change:
// an album or a few songs of the listener's own go to it whole, and ETA's choices one at a time (`batch`). Only what comes after those can change (`open`).
// It asks ETA one question at a time, and each has a number: an answer that is late, or comes twice, changes nothing (`take`).
import Foundation

struct MusicList {
    struct Row: Identifiable, Equatable {
        var track: Track
        var mood: Mood?    // ETA's choice, and by which mood; nil: the listener's own
        var why: String?   // why it was chosen, in the engine's own words
        var id: Track.ID { track.id }
    }
    struct Question: Equatable, Sendable {
        let number: Int, mood: Mood
        let fresh: Bool       // other songs for those that ETA chose before; else more of them
        let instead: Bool     // the library's shuffle, as the engine had no answer
        let played: [String]  // the paths of all songs before the first answer, the oldest first
        let after: Track.ID?  // the last of them
    }

    private(set) var rows: [Row] = []
    private(set) var now: Track.ID?         // the song that plays, is on its way, or played last
    private(set) var given: [Track] = []    // the songs the player has, in its order
    private(set) var revision = 0           // of ETA's choices
    private(set) var question: Question?    // still without an answer
    static let few = 5, most = 100, batch = 200   // fewer than `few` to come: more are asked for. most: so many stay that were played. batch: what etad takes

    init() {}
    /// The listener's own songs, of which none was played.
    init(_ songs: [Track]) { rows = songs.map { Row(track: $0) } }

    var tracks: [Track] { rows.map(\.track) }
    var at: Int? { now.flatMap { n in rows.firstIndex { $0.id == n } } }
    /// What comes after the song that plays.
    var next: ArraySlice<Row> { rows[((at ?? -1) + 1)...] }
    /// The row that comes next, of those that can be played.
    var following: Int? { next.indices.first { rows[$0].track.playable } }
    /// Whether the player goes on by itself to the song that comes next here.
    var led: Bool {
        guard let i = given.firstIndex(where: { $0.id == now }), i + 1 < given.count, let f = following else { return false }
        return given[i + 1].id == rows[f].id
    }

    // MARK: what plays

    mutating func plays(_ id: Track.ID) {
        guard id != now, let i = rows.firstIndex(where: { $0.id == id }) else { return }
        now = id
        if i > Self.most { rows.removeFirst(i - Self.most) }
    }

    /// The listener's own choice comes right after the song that plays, in place of an earlier one that isn't over. ETA's choices stay below it. The row to play.
    mutating func choose(_ songs: [Track], from: Int) -> Int {
        let i = (at ?? -1) + 1
        rows.replaceSubrange(i..., with: songs.map { Row(track: $0) } + rows[i...].filter { $0.mood != nil })
        return i + from
    }

    /// Where these songs begin, if they are what the listener chose last and one of them is the song that plays.
    func stands(_ paths: [String]) -> Int? {
        guard let at else { return nil }
        return (max(0, at - paths.count + 1)...at).first { i in
            i + paths.count <= rows.count && rows[i ..< i + paths.count].allSatisfy { $0.mood == nil } && rows[i ..< i + paths.count].map(\.track.url.path) == paths
        }
    }

    /// The last choice couldn't be played, and the song before it plays on.
    mutating func back(to old: MusicList) { (rows, now, question) = (old.rows, old.now, nil) }

    /// What the player gets to play this row: with the songs before it, for Previous, and none after it that may still change.
    func batch(_ row: Int) -> (songs: [Track], start: Int) {
        let from = max(0, row - 50)
        var end = row + 1
        if rows[row].mood == nil { while end < min(rows.count, from + Self.batch), rows[end].mood == nil { end += 1 } }
        let picked = (from..<end).filter { rows[$0].track.playable || $0 == row }
        return (picked.map { rows[$0].track }, picked.firstIndex(of: row)!)
    }
    mutating func gave(_ songs: [Track]) { given = songs }

    // MARK: ETA's choices

    /// The first row that may change: below what plays, what the player has and what the listener chose.
    private var open: Int {
        let has = Set(given.map(\.id))
        return max(at ?? -1, rows.lastIndex { has.contains($0.id) } ?? -1, next.lastIndex { $0.mood == nil } ?? -1) + 1
    }
    /// How many of ETA's choices are still to come.
    var ahead: Int { rows[open...].count }

    /// The question to ask, if there is one: not for more while an answer is on its way.
    mutating func ask(_ mood: Mood, fresh: Bool, instead: Bool = false) -> Question? {
        if !fresh, question != nil { return nil }
        var kept = fresh ? rows[..<open] : rows[...]
        if kept.isEmpty, let first = rows.first { kept = [first] }   // nothing was ever played: the engine goes by the song that will be
        revision += 1
        question = Question(number: revision, mood: mood, fresh: fresh, instead: instead, played: kept.map(\.track.url.path), after: kept.last?.id)
        return question
    }
    /// False: another question was asked since, or this one has its answer. None: there was no answer.
    mutating func take(_ new: [Row], for q: Question) -> Bool {
        guard question == q else { return false }
        question = nil
        let kept = !q.fresh ? rows.count : max(open, q.mood == .shuffle ? 0 : rows.firstIndex { $0.id == q.after }.map { $0 + 1 } ?? 0)
        let since = Set(rows[..<((at ?? -1) + 1)].map(\.track.url.path)).subtracting(q.played)   // played while they were looked for
        var there = since.union(rows[..<kept][((at ?? -1) + 1)...].map(\.track.url.path))        // and what is still to come
        let new = new.filter { there.insert($0.track.url.path).inserted }
        if new.isEmpty { return true }
        revision += 1
        rows.replaceSubrange(kept..., with: new)
        return true
    }

    /// ETA's choices that can't be played any more.
    mutating func lose(_ gone: (Row) -> Bool) {
        if let i = at, given.isEmpty || !given.contains(where: { $0.id == now }), gone(rows[i]) { now = i > 0 ? rows[i - 1].id : nil; rows.remove(at: i) }
        let from = open
        rows.replaceSubrange(from..., with: rows[from...].filter { !gone($0) })
    }
}

// MARK: - Kept for the next start

/// As it is saved: with what a row shows, so that nothing has to be read from a NAS that is off. What was asked, and what the player had, is not in it: both are over then.
extension MusicList: Codable {
    private struct Kept: Codable { var path, title, artist, album, format: String, seconds: Double, mood: Mood?, why: String? }
    private enum Key: CodingKey { case rows, at }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        rows = try c.decode([Kept].self, forKey: .rows).map { k in
            var t = Track(url: URL(fileURLWithPath: k.path, isDirectory: false), title: k.title, artist: k.artist, format: k.format)
            t.album = k.album; t.seconds = k.seconds
            return Row(track: t, mood: k.mood, why: k.why)
        }
        now = try c.decodeIfPresent(Int.self, forKey: .at).flatMap { rows.indices.contains($0) ? rows[$0].id : nil }
    }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: Key.self)
        let some = rows.filter { $0.track.playable || $0.id == now }   // one that can't be played would look as if it could
        try c.encode(some.map { r in Kept(path: r.track.url.path, title: r.track.title, artist: r.track.artist, album: r.track.album, format: r.track.format, seconds: r.track.seconds, mood: r.mood, why: r.why) }, forKey: .rows)
        try c.encodeIfPresent(some.firstIndex { $0.id == now }, forKey: .at)
    }
}
