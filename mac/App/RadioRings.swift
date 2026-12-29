// The rings in the player's bar: a radio from the song that plays. SPDX-License-Identifier: MIT
//
// What it finds stands in the playlist right below that song, and the player gets it when the song ends or Next is pressed (Player.steer, Player.run): the song that plays never starts anew.
// (Player.radio is something else: internet radio, RadioPlay.swift.)
import SwiftUI

@MainActor final class SongRadio: ObservableObject {
    struct Session {
        var mood: Mood, seed: Track?
        var events: [RadioEvent] = []
        var played: [String] = []       // paths, the oldest first; the song that plays is the last one
        var songs: Set<Track.ID> = []   // all it has found, also those that have left the playlist

        mutating func hears(_ t: Track) { played.removeAll { $0 == t.url.path }; played.append(t.url.path) }
    }
    @Published private(set) var on: Session?
    @Published private(set) var note: String?
    @Published private(set) var finding: Mood?   // its songs are on their way
    private(set) var last = Mood.balanced        // a click on the rings starts with it
    private(set) var hearing = Hearing<Track.ID>()
    weak var p: Player?
    // The test has its own.
    var library: @Sendable () -> [MixSong]? = { MixLibrary.read() }
    var addOn: @Sendable () throws -> URL = { try SuggestAddon.find(trusted: { MetaEngine.trusted($0) }) }
    var log: (RadioEvent, Track, Mood) -> Void = { RadioLog.write($0, title: $1.title, artist: $1.artist, album: $1.album, mood: $2) }

    private struct Job: Sendable { let number: Int, mood: Mood, seed: Track?, played: [String], events: [RadioEvent], after: Track?, append: Bool, asked: Int }
    private var number = 0                             // only the last one asked for counts
    private var jobs: [Bool: Task<Void, Never>] = [:]  // true: the library's shuffle, which doesn't wait for a slow add-on
    private var known: [MixSong]?                      // the library, for as long as the radio is on
    nonisolated private static let many = 25, few = 5, limit = 10.0   // seconds, for reading the files

    // MARK: what plays

    /// The song that plays or is on its way. Not simply the one of the last status: that may be late and still show one that was skipped.
    var current: Track? {
        guard let p, let t = p.starting ?? (p.player == nil && (answers || p.stopped != nil) ? nil : hearing.id.flatMap { track($0) }) else { return nil }
        return t.station == nil ? t : nil
    }
    /// Without an answer from etad the song most likely plays on. An output of this Mac answers by itself, also where no etad runs.
    private var answers: Bool { p?.here != nil || p?.status["ok"] as? Bool != false }
    private func track(_ id: Track.ID) -> Track? { p?.queue.first { $0.id == id } ?? p?.tracks.first { $0.id == id } }

    /// From each status, or without one: this song has just begun, at `from`.
    func heard(_ t: Track?, _ player: [String: Any]?, from: Double = 0) {
        guard player != nil || t != nil || answers else { return }
        let before = hearing.id, t = t?.station == nil ? t : nil
        let was = hearing.status(t?.id, at: player?["position_s"] as? Double ?? from, of: player?["duration_s"] as? Double ?? 0, playing: player == nil || player?["state"] as? String == "playing", now: .now)
        if hearing.id != before { turned(was) }
    }
    /// Next was pressed, or a song's end was near: `t` plays now.
    func next(to t: Track?) {
        turned(hearing.next(to: t?.id, now: .now))
        if t == nil, on != nil, let mood = finding { fetch(mood) }   // stopped: what it finds now plays at once
    }
    /// The user went elsewhere: the song that is left was neither skipped nor heard to its end.
    func jumped() { hearing.back() }

    /// Another song plays. Only what became of the radio's own songs counts.
    private func turned(_ was: (Track.ID, RadioEvent.Kind)?) {
        guard on != nil else { return }
        if let t = current { on?.hears(t) }
        if let (id, kind) = was, on?.songs.contains(id) == true, let t = track(id), let mood = on?.mood {
            let e = RadioEvent(path: t.url.path, kind: kind)
            on?.events.append(e)
            log(e, t, mood)
            if case .skip = kind { return fetch(finding ?? mood) }   // the song that plays now is still of the old choice, and isn't cut off
        }
        refill()
    }
    func refill() {
        if finding == nil, current != nil, ahead.count < Self.few, let mood = on?.mood { fetch(mood, append: true) }
    }

    // MARK: its place in the playlist

    /// Also the song that played last: another one may have begun while the first were looked for.
    func has(_ t: Track) -> Bool { on.map { $0.songs.contains(t.id) || $0.seed?.url == t.url || $0.played.last == t.url.path } ?? false }
    /// The row after its last song. Nil: it has none in the playlist.
    var end: Int? { on.flatMap { s in p?.tracks.lastIndex { s.songs.contains($0.id) } }.map { $0 + 1 } }
    /// The song its songs stand below: the one that plays, or that played last.
    private var here: Track? { current ?? p?.stopped ?? p?.last }
    private var ahead: [Track] {
        guard let p, let on else { return [] }
        return p.tracks[((p.spot(here) ?? -1) + 1)...].filter { on.songs.contains($0.id) }
    }

    // MARK: on and off

    /// Also for another mood while it is on: then only the songs to come are other ones.
    func start(_ mood: Mood) {
        if mood.engine != nil { last = mood }
        fetch(mood)
    }

    /// The songs to come leave the playlist, and it goes on below the song that plays.
    func stop() {
        number += 1; finding = nil; note = nil; known = nil; jobs = [:]
        guard let p, on != nil else { return }
        let t = current, gone = Set(ahead.map(\.id))
        on = nil
        if !gone.isEmpty { p.tracks.removeAll { gone.contains($0.id) }; p.save() }
        if let t { p.owe(t) }
    }

    private func fetch(_ mood: Mood, append: Bool = false) {
        guard let p else { return }
        let now = current ?? p.shown.flatMap { $0.station == nil ? $0 : nil }
        let seed = on.flatMap { $0.mood == mood || $0.mood.engine != nil ? $0.seed : nil } ?? now   // after a shuffle a mood starts from the song that plays, as at first
        guard mood.engine == nil || seed != nil else { note = "Play a song first, or shuffle your library"; return }
        let heard = on?.played ?? now.map { [$0.url.path] } ?? [], come = ahead, queued = append ? come : []
        let over = p.tracks.filter { t in on?.songs.contains(t.id) == true && !heard.contains(t.url.path) && !come.contains(t) }   // the user went past these, and they still stand there
        number += 1; finding = mood; note = nil
        let j = Job(number: number, mood: mood, seed: seed, played: over.map(\.url.path) + heard + queued.map(\.url.path), events: on?.events ?? [], after: queued.last ?? now, append: append, asked: p.asked)
        let own = mood.engine == nil, before = jobs[own], known = known, library = library, addOn = addOn
        jobs[own] = Task.detached {
            await before?.value   // Next pressed ten times doesn't start ten of them
            guard await self.number == j.number else { return }
            let songs = own ? known ?? library() : nil
            await self.came(Result { try Self.songs(j, songs, addOn) }, songs, j)
        }
    }

    /// What the radio plays next, as far as it can be played. Slow.
    private nonisolated static func songs(_ j: Job, _ library: [MixSong]?, _ addOn: () throws -> URL) throws -> [Track] {
        var all: [Track] = []
        if let mood = j.mood.engine {
            let paths = try SuggestAddon.ask(addOn(), .init(seed: j.seed?.url.path ?? "", mood: mood, count: many, played: j.played, feedback: j.events)), found = playable(paths, by: .now + limit)
            all = paths.compactMap { found[$0] }
        } else {
            guard let library, !library.isEmpty else { throw SuggestAddon.Failure.library }
            let told = Set(j.events.map(\.path) + [j.after?.url.path].compactMap { $0 }), some = Dictionary(library.lazy.filter { told.contains($0.path) }.map { ($0.path, $0) }) { a, _ in a }
            var after = j.after.map { t in some[t.url.path] ?? MixSong(path: t.url.path, title: t.title, artist: t.artist, album: t.album, genre: "", bpm: nil) }
            var chance = SystemRandomNumberGenerator()
            let taste = Taste(j.events, in: some), end = Date.now + limit
            var from = library, used = Set(j.played), gone: Set<String>
            repeat {
                let picked = Shuffle.pick(many - all.count, from: from, after: after, used: used, taste: taste, using: &chance), found = playable(picked.map(\.path), by: end)
                gone = []
                var gap = false
                for s in picked {
                    guard let t = found[s.path] else { gone.insert(s.path); gap = true; continue }
                    if gap, let after, s.near(after) { continue }   // the song that stood between them can't be played
                    guard !all.contains(where: { $0.id == t.id }) else { break }   // a small library: each song once for now, more come later
                    gap = false; after = s; used.insert(s.path); all.append(t)
                }
                let taken = Set(all.map(\.url.path)); from.removeAll { gone.contains($0.path) || taken.contains($0.path) }
            } while !gone.isEmpty && all.count < many && end > .now
        }
        if all.isEmpty { throw SuggestAddon.Failure.failed }
        return all
    }

    /// Those of these files that can be played. One that doesn't answer in time, on a drive that has gone, can't: its thread is left to wait alone.
    private nonisolated static func playable(_ paths: [String], by end: Date) -> [String: Track] {
        final class Found: @unchecked Sendable { let lock = NSLock(); var tracks: [String: Track] = [:] }
        let found = Found(), done = DispatchSemaphore(value: 0), paths = Set(paths)
        for path in paths {
            Thread.detachNewThread {
                let t = Track(URL(fileURLWithPath: path, isDirectory: false))
                if t.playable { found.lock.withLock { found.tracks[path] = t } }
                done.signal()
            }
        }
        let limit = DispatchTime.now() + max(0, end.timeIntervalSinceNow)
        for _ in paths where done.wait(timeout: limit) == .timedOut { break }
        return found.lock.withLock { found.tracks }
    }

    private func came(_ found: Result<[Track], Error>, _ library: [MixSong]?, _ j: Job) {
        guard let p, number == j.number else { return }   // another mood, a skip or Stop Radio came after it
        finding = nil
        let t = current
        if on == nil, p.asked != j.asked, let t, t.url != j.seed?.url { return }   // another song was chosen before the radio began
        var s = on ?? Session(mood: j.mood, seed: j.seed, played: j.played)
        if let t { s.hears(t) }
        var new = ((try? found.get()) ?? []).filter { !s.played.contains($0.url.path) || j.played.contains($0.url.path) }   // without what was played while they were looked for
        if new.isEmpty {
            var why = SuggestAddon.Failure.failed
            if case .failure(let e as SuggestAddon.Failure) = found { why = e }
            note = why.said; return
        }
        if j.mood == .shuffle, let t = (j.append ? ahead.last : nil) ?? t, let i = new.firstIndex(where: { !MixSong.near($0.artist, t.artist) && !MixSong.near($0.album, t.album) }) { new.removeFirst(i) }   // another song than they were chosen for may play now
        if s.mood != j.mood { (s.mood, s.seed) = (j.mood, j.seed) }
        let gone = j.append ? [] : Set(ahead.map(\.id)), into = p.spot((j.append ? ahead.last : nil) ?? here).map { $0 + 1 } ?? p.tracks.count
        var rows = p.tracks[..<into].filter { !gone.contains($0.id) }   // all of them are below `into`
        rows += new + p.tracks[into...].filter { !gone.contains($0.id) }
        s.songs.formUnion(new.map(\.id))
        known = library ?? known
        p.tracks = rows; on = s; p.save()
        if let t { if !j.append { p.owe(t) } }   // after an append the player's queue is right, only shorter
        else if p.player != nil { note = "Added to your playlist" }   // the player has a song this window doesn't know, which isn't cut off
        else if p.asked == j.asked, p.opening != p.asked, let i = rows.firstIndex(where: { $0.id == new[0].id }) { p.play(row: i) }   // unless Stop was pressed meanwhile
    }
}

// MARK: - How it looks

struct Rings: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: r.midX, y: r.midY), most = min(r.width, r.height) / 2
        for (radius, from) in [(most - 1, -20.0), (most / 2 - 0.5, 160)] {
            p.addPath(Path { $0.addArc(center: c, radius: radius, startAngle: .degrees(from), endAngle: .degrees(from + 290), clockwise: false) })
        }
        return p
    }
}

/// Starts the radio, and shows its window. Never greyed: the library can be shuffled with nothing playing.
struct RingsButton: View {
    @ObservedObject var r: SongRadio
    @State private var open = false
    @State private var closed = Date.distantPast

    var body: some View {
        Button(action: click) {
            Rings().stroke(r.on == nil ? Color.primary.opacity(0.55) : .accentColor, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                .frame(width: 20, height: 20).frame(width: 30, height: 40).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Radio from this song").accessibilityLabel("Radio from this song").accessibilityValue(r.on == nil ? "Off" : "On")
        .popover(isPresented: $open, arrowEdge: .top) { RingsMenu(r: r) }
        .onChange(of: open) { if !$1 { closed = .now } }
    }

    private func click() {
        if open || closed.timeIntervalSinceNow > -0.3 { open = false; return }   // the click itself may have closed it already
        if r.on == nil, r.finding == nil { r.start(r.last) }
        open = true
    }
}

struct RingsMenu: View {
    @ObservedObject var r: SongRadio

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Radio").font(.headline)
                Spacer(minLength: 8)
                if r.finding != nil { ProgressView().controlSize(.small).accessibilityLabel("Looking for songs") }
            }.frame(height: 20).padding(.horizontal, 8)
            if let on = r.on, let from = on.mood == .shuffle ? "your library" : on.seed?.title { Text("From \(from)").font(.callout).foregroundStyle(.secondary).lineLimit(1).padding(.horizontal, 8).padding(.bottom, 4) }
            ForEach(Mood.allCases.filter { $0.engine != nil }, id: \.self) { row($0) }
            line
            row(.shuffle)
            line
            RingsRow(title: "Stop Radio") { r.stop() }.disabled(r.on == nil && r.finding == nil)
            if let note = r.note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.top, 6) }
        }.padding(8).frame(width: 230)
    }

    private var line: some View { Divider().padding(.horizontal, 8).padding(.vertical, 4) }
    private func row(_ m: Mood) -> some View { RingsRow(title: m.title, chosen: (r.finding ?? r.on?.mood) == m) { r.start(m) } }
}

struct RingsRow: View {
    let title: String
    var chosen = false
    let act: () -> Void
    @State private var over = false
    @Environment(\.isEnabled) private var can

    var body: some View {
        Button(action: act) {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                if chosen { Image(systemName: "checkmark").font(.caption.weight(.semibold)).accessibilityHidden(true) }
            }.padding(.horizontal, 8).frame(height: 26).contentShape(Rectangle())
                .background(Color.primary.opacity(over && can ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).opacity(can ? 1 : 0.4).onHover { over = $0 }.accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
