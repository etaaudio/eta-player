// ETA Player: a drag-and-drop music player for the Mac, bit-perfect. SPDX-License-Identifier: MIT
//
// It plays through etad's own player (the `eta play` path), which feeds the network stream
// directly: macOS's mixer and volume are never in the way, the same result as hog mode on the
// "ETA" device. Each track is read into RAM before it plays, and the next one while it plays.
// The settings eta-tui offers (send cycle, receiver buffer and DAC, DSD, network path, pairing) sit
// in the panel beside the playlist (EtaPanel.swift, in eta-sender). The bar and the panel are macOS's own parts: Liquid Glass from macOS 26. Talks to etad over XPC (play: it hands over the files, opened here as the
// user) and its status socket (everything else, docs/status-socket.md).
import AudioToolbox
import AVFoundation
import Combine
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Tracks

struct Track: Identifiable, Hashable {
    let id = UUID()
    let url: URL
    var title = "", artist = "", album = "", format = ""
    var seconds = 0.0
    var playable = false
    var station: Station?   // radio, not a file (RadioPlay.swift)

    static let extensions: Set<String> = ["flac", "m4a", "alac", "wav", "wave", "aif", "aiff", "aifc", "caf", "dsf", "dff", "mp3", "aac", "wma"]

    init(url: URL, title: String, artist: String, format: String) { (self.url, self.title, self.artist, self.format, playable) = (url, title, artist, format, true) }

    /// Title, length and format from the file (macOS's AudioToolbox, as etad decodes it).
    init(_ url: URL) {
        self.url = url
        title = url.deletingPathExtension().lastPathComponent
        if ["dsf", "dff"].contains(url.pathExtension.lowercased()), let t = SongTags(url) {   // DSF/DFF: etad reads these itself (decode.c), AudioToolbox can't
            (format, seconds, playable) = ("\(t.format.label) \(t.channels == 2 ? "(beta)" : "not stereo")", t.seconds, t.channels == 2 && t.format.rate > 0)
            let named = SongTags.named(url)
            title = t.title.isEmpty ? named.title : SongTags.clean(t.title)
            artist = t.artist.isEmpty ? named.artist : t.artist
            album = t.album.isEmpty ? named.album : t.album
            return
        }
        if url.pathExtension.lowercased() == "wma", let t = SongTags(url) {   // the same: etad's own decoder plays it, and AudioToolbox doesn't know it
            let no = Self.wmaRefused(url), khz = t.format.rate % 1000 == 0 ? "\(t.format.rate / 1000)" : String(format: "%.1f", Double(t.format.rate) / 1000)
            (format, seconds, playable) = (no ?? "WMA \(khz)" + (t.channels == 1 ? " mono" : ""), t.seconds, no == nil)
            if !t.title.isEmpty { title = t.title }
            (artist, album) = (t.artist, t.album)
            return
        }
        var af: AudioFileID?
        guard AudioFileOpenURL(url as CFURL, .readPermission, 0, &af) == noErr, let af else { format = "unreadable"; return }
        defer { AudioFileClose(af) }
        var d = AudioStreamBasicDescription()
        var sz = UInt32(MemoryLayout.size(ofValue: d))
        AudioFileGetProperty(af, kAudioFilePropertyDataFormat, &sz, &d)
        sz = UInt32(MemoryLayout<Double>.size)
        AudioFileGetProperty(af, kAudioFilePropertyEstimatedDuration, &sz, &seconds)
        var info: Unmanaged<CFDictionary>?
        sz = UInt32(MemoryLayout<Unmanaged<CFDictionary>?>.size)
        if AudioFileGetProperty(af, kAudioFilePropertyInfoDictionary, &sz, &info) == noErr,
           let i = info?.takeRetainedValue() as? [String: Any] {
            if let t = i[kAFInfoDictionary_Title] as? String, !t.isEmpty { title = t }
            artist = i[kAFInfoDictionary_Artist] as? String ?? ""
            album = i[kAFInfoDictionary_Album] as? String ?? ""
        }
        // The source bit depth, as etad's decoder sees it (decode.c source_bits); 0 = lossy or float.
        let f = SoundFormat(d, url), pcm = d.mFormatID == kAudioFormatLinearPCM
        let bits = pcm && d.mFormatFlags & kAudioFormatFlagIsFloat != 0 ? 0 : f.bits, name = pcm ? url.pathExtension.uppercased() : f.kind
        let khz = d.mSampleRate.truncatingRemainder(dividingBy: 1000) == 0 ? "\(Int(d.mSampleRate / 1000))" : String(format: "%.1f", d.mSampleRate / 1000)
        playable = [0, 16, 24, 32].contains(bits) && [1, 2].contains(d.mChannelsPerFrame)
        format = d.mChannelsPerFrame > 2 ? "\(name) not stereo" : (bits > 0 ? "\(name) \(bits)/\(khz)" : pcm ? "\(name) float/\(khz)" : "\(name) \(khz)") + (d.mChannelsPerFrame == 1 ? " mono" : "")
    }
}

extension Track {
    /// Why a WMA file can't play here ("protected WMA", "WMA Pro"); nil: it does. Its start is enough to know.
    static func wmaRefused(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url), let head = try? h.read(upToCount: 24), head.count == 24 else { return "unreadable" }
        defer { try? h.close() }
        let size = head.suffix(8).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }   // the head's own, with the cover in it
        guard size < 1 << 25, (try? h.seek(toOffset: 0)) != nil, let start = try? h.read(upToCount: Int(size) + 1 << 18) else { return "unreadable" }
        return start.withUnsafeBytes { b -> String? in
            var why: UnsafePointer<CChar>?
            if let w = eta_wma_open(b.bindMemory(to: UInt8.self).baseAddress, b.count, nil, &why) { eta_wma_close(w); return nil }
            let no = why.map { String(cString: $0) } ?? ""
            return no == "protected" ? "protected WMA" : no.hasPrefix("WMA ") ? no : "unreadable"
        }
    }
}

/// Files and folders (recursively, in name order) to the audio files among them.
func audioFiles(_ urls: [URL]) -> [URL] {
    urls.filter { !$0.pathComponents.contains("@eaDir") }.flatMap { u -> [URL] in   // @eaDir: a Synology's own copies, also in playlists saved with them
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &dir) else { return [] }
        if !dir.boolValue { return Track.extensions.contains(u.pathExtension.lowercased()) ? [u] : [] }
        let all = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)?.compactMap { $0 as? URL } ?? []
        return all.filter { Track.extensions.contains($0.pathExtension.lowercased()) && !$0.pathComponents.contains("@eaDir") }
            .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}

/// What was dropped on the playlist: its songs, in the order of the drop, and its folders with and without any. The folders by their real path, as the library names them.
func dropped(_ urls: [URL]) -> (songs: [URL], folders: [URL], empty: [URL]) {
    var songs: [URL] = [], folders: [URL] = [], empty: [URL] = []
    for u in urls {
        var dir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: u.path, isDirectory: &dir), dir.boolValue else { songs += audioFiles([u]); continue }
        let d = realpath(u.path, nil).map { p in defer { free(p) }; return URL(fileURLWithPath: String(cString: p)) } ?? u, new = audioFiles([d])
        songs += new
        if new.isEmpty { empty.append(d) } else { folders.append(d) }
    }
    return (songs, folders, empty)
}

// MARK: - Model

@MainActor final class Player: ObservableObject {
    static let shared = Player()   // not the window's: that can be closed and opened again, while the music goes on. (The tests make their own)
    @Published var tracks: [Track] = []
    @Published var status: [String: Any] = [:] { didSet { if let t = playing { if t != last { last = t }; mark(t) }; keepPlace() } }
    @Published var peers: [String: Any] = [:]
    @Published var interfaces: [String: Any] = [:]
    @Published var message: String?
    @Published var loading = 0
    private var unread: [String] = []   // the saved playlist's files that are not in tracks yet
    private var restoring: Task<Void, Never>?
    var queue: [Track] = []   // the songs etad has, in its order
    private var timer: Timer?
    private var ticks = 0
    var watched = false   // by a phone (Remote.swift)
    var asked = 0   // songs asked for so far
    var switches = 0   // switches to ODE that etad took: a status read before one has the older switch
    var radio: (stream: RadioStream, asked: Int, ready: Bool, dir: URL?)?   // the station that is on, by `asked`: only its news counts. ready: it has sound, and goes to the player. dir: where the pipe is that an output of this Mac opens
    @Published var waiting = false   // for a station that was lost
    @Published var starting: Track?   // the last one, on its way to etad
    var stopped: Track? { didSet { rests = false; if let stopped { last = stopped } } }   // the music ended during this song: Play starts it again,
    @Published private(set) var last: Track? { didSet { keep(); if last?.url != oldValue?.url { away = false } } }   // the song that played last, also before a restart: it shows while nothing plays, and Play starts it
    @Published private(set) var away = false   // its file can't be reached
    struct Place: Codable, Equatable { var path: String, at: Double }
    private(set) var place: Place?   // where the last file is or was, also before a restart: it goes on there. One for all songs, not one each. A station leaves it alone, so that the song goes on after the radio
    private var saved: Place?
    private var wanted: String?   // Play was pressed for a song of the saved playlist that isn't read yet, for as long as `opening` is `asked`
    var picked = false            // unless another row was selected since a song was started
    private(set) var rests = false   // it is a station that was paused, not stopped: the media keys are still its
    var send = Etad.play, ask: @Sendable (String) -> [String: Any] = { Etad.ask($0) }   // the test has its own
    @Published private(set) var here = Here.shared.device   // the music goes to this Mac's own output; nil: a receiver
    @Published private(set) var hereVolume = -1.0   // that output's own, 0 to 1; -1: it has none
    private var troubleAt = 0
    var moving: Task<Void, Never>?   // to another output, a stop, or a song being handed over: the next one waits for it
    let rings = SongRadio()   // the radio from a song (RadioRings.swift)
    var owed: Track.ID?       // after this song the player's queue isn't what the playlist says; nil: it is, or no radio was on
    private var handing: Task<Void, Never>?   // the songs after this one are made ready, to be handed over at its end
    private var given = 0     // the last `asked` that the player has answered: `queue` is what it has
    private var awake: NSObjectProtocol?

    init() {
        rings.p = self
        unread = UserDefaults.standard.stringArray(forKey: "playlist") ?? []
        last = Self.kept()   // no didSet in here
        place = UserDefaults.standard.data(forKey: "lastPlace").flatMap { try? JSONDecoder().decode(Place.self, from: $0) }; saved = place
        restore()
        reach()
        for n in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.reach() } }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.reach() } }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    var player: [String: Any]? { status["player"] as? [String: Any] }
    @Published private(set) var opening = -1   // the album whose songs are being read, by `asked`
    var busy: Bool { player != nil || starting != nil || opening == asked }   // also between two songs: there is something to stop
    var paused: Bool { ["paused", "pausing"].contains(player?["state"] as? String) }
    var pausing: Bool { player?["state"] as? String == "pausing" }   // the receiver doesn't answer, and plays the songs it has stored
    var currentRow: Int? {
        guard let t = playing else { return nil }
        return tracks.firstIndex { $0.id == t.id }
    }
    /// The song that plays, also when it was taken off the playlist meanwhile.
    var playing: Track? {
        guard let pl = player else { return nil }
        if let i = pl["index"] as? Int, i >= 1, i <= queue.count { return queue[i - 1] }
        let named = tracks.filter { $0.url.lastPathComponent == pl["track"] as? String }   // etad played on while ETA Player was closed: by the file's name
        return named.count == 1 ? named[0] : nil   // "01.flac" may be any album's
    }

    /// What the player shows: the song that plays or is on its way, else the last one. Nil only if nothing was ever played, or if etad plays a file of another program.
    var shown: Track? { player != nil ? playing : starting ?? last }

    private struct Last: Codable { var path, title, artist, album, format: String, seconds: Double, station: Station? }
    private func keep() {
        guard let t = last, let d = try? JSONEncoder().encode(Last(path: t.url.path, title: t.title, artist: t.artist, album: t.album, format: t.format, seconds: t.seconds, station: t.station)) else { return }
        UserDefaults.standard.set(d, forKey: "lastPlayed")
    }
    private static func kept() -> Track? {
        guard let l = UserDefaults.standard.data(forKey: "lastPlayed").flatMap({ try? JSONDecoder().decode(Last.self, from: $0) }) else { return nil }
        if let s = l.station { return Track(s) }   // without the song it played then
        var t = Track(url: URL(fileURLWithPath: l.path, isDirectory: false), title: l.title, artist: l.artist, format: l.format)
        t.album = l.album; t.seconds = l.seconds
        return t
    }

    private func mark(_ t: Track) {
        guard t.station == nil, let pl = player, pl["state"] as? String != "loading" else { return }
        let at = pl["position_s"] as? Double ?? 0
        if at > 0 || place?.path != t.url.path { place = Place(path: t.url.path, at: at) }   // 0 in the same song: etad says so until it has gone to the place it was sent to
    }
    /// Not every second: a playlist of thousands of paths is saved with it.
    private func keepPlace() {
        guard let place, player == nil ? place != saved : place.path != saved?.path || abs(place.at - (saved?.at ?? 0)) >= 5, let d = try? JSONEncoder().encode(place) else { return }
        UserDefaults.standard.set(d, forKey: "lastPlace"); saved = place
    }
    /// Where this song starts, in seconds. Not behind its end: another file may have its name by now.
    func startsAt(_ t: Track) -> Double {
        guard let place, place.path == t.url.path, t.seconds <= 0 || place.at < t.seconds else { return 0 }
        return place.at
    }

    /// Asks whether the last song's file is there, when that may have changed: not all the time, or a NAS never sleeps. One that doesn't answer for 3 seconds counts as away until it does.
    func reach() {
        guard player == nil, let t = last, t.station == nil else { away = false; return }
        let path = t.url.path
        var answered = false
        func say(_ gone: Bool) { if player == nil, last?.url.path == path, away != gone { away = gone } }
        DispatchQueue.global(qos: .utility).async {
            let there = access(path, F_OK) == 0
            DispatchQueue.main.async { MainActor.assumeIsolated { answered = true; say(!there) } }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { MainActor.assumeIsolated { if !answered { say(true) } } }
    }

    /// "Bit-perfect · 16-bit / 44.1 kHz", or "Not bit-perfect · AAC 44.1": lossy and float files are made into 24-bit PCM. Only the format for a Mac's own speakers (`plain`) and what is converted or turned down. A DSD track: its own rate and how it travels, not the DoP carrier's 24-bit PCM rate.
    var quality: String? {
        guard let pl = player, let f = pl["format"] as? String, let r = pl["rate"] as? Int, r > 0 else { return nil }   // 0: it loads
        if let to = pl["to_rate"] as? Int, to > 0 {
            let loud = pl["loud"] as? Int ?? 100, cross = pl["crossfeed"] as? Bool == true, dsd = pl["to_dsd"] as? Int ?? 0
            let from = pl["format"] as? String == "24-bit" ? (playing?.format ?? "").split(separator: " ").first.map { $0 + " · " } ?? "" : ""   // a lossy song (windows/lossy.h)
            let made = from + (loud < 100 ? "Volume \(loud) % · " : "") + (cross ? "Crossfeed · " : "")
            if dsd > 0 { return made + "Converted to DSD\(dsd) · DoP" }
            return made + "\(to == r && (loud < 100 || cross) && !(here == nil && status["dither"] as? String == "off") ? "Dithered" : "Converted") to \(pl["to_bits"] as? Int ?? 0)-bit / \(String(format: "%g", Double(to) / 1000)) kHz"
        }
        let plain = pl["plain"] as? Bool == true, bits = "\(f.prefix { $0.isNumber })-bit / \(String(format: "%g", Double(r) / 1000)) kHz"
        if plain { return playing?.format ?? bits }
        if let dsd = pl["dsd_rate"] as? Int, dsd > 0, pl["bit_perfect"] as? Bool == false { return "\(dsdName(dsd)) · Converted to PCM, \(bits)" }   // for a DAC that takes no such DSD
        if pl["bit_perfect"] as? Bool == false { return "Not bit-perfect · " + (playing?.format ?? "\(String(format: "%g", Double(r) / 1000)) kHz") }
        let dsd = pl["dsd_rate"] as? Int ?? 0, dop = pl["dop"] as? Bool ?? false
        return dsd > 0 ? "Bit-perfect · \(dsdName(dsd)) · \(dop ? "DoP" : "native DSD")"
                       : "Bit-perfect · " + bits
    }

    @discardableResult func poll() -> Task<Void, Never>? {
        // Each status redraws the whole window, track table included: once a second (the clock shows
        // seconds), and not at all while nothing is loaded and no window of ours can be seen.
        guard watched || busy || NSApp.windows.contains(where: { $0.canBecomeKey && $0.isVisible && $0.occlusionState.contains(.visible) }) else { return nil }
        ticks += 1
        let mine = asked, over = switches, ask = ask, moving = moving, slow = ticks % 2 == 1   // pairing and network lists: every 2 s
        return Task.detached {
            await moving?.value   // before a stop is done it would still say "playing"
            var s = ask("status")
            let out = Here.shared.device, h = out == nil ? nil : Here.shared.state()
            if let h { s["player"] = h.player }   // nil takes away etad's own
            let p = slow ? ask("peers") : nil, i = slow ? ask("interfaces") : nil
            await MainActor.run { [s] in
                guard self.here == out, self.asked == mine, self.switches == over, self.moving == moving else { return }   // another output or song was chosen meanwhile, or none, or handed over: its place is in another queue
                if let h {
                    if h.volume != self.hereVolume { self.hereVolume = h.volume }
                    if h.at != self.troubleAt { self.troubleAt = h.at; if !h.trouble.isEmpty { self.message = h.trouble; if h.player == nil { self.remember() } } }
                }
                // redraw only on a change: an idle status is the same poll after poll
                let was = self.player, song = self.playing
                if !(s as NSDictionary).isEqual(to: self.status) { self.status = s }
                if self.starting == nil || self.given == mine { self.rings.heard(self.playing, self.player) }   // while a song is handed over, the place may be one in either queue
                if !s.isEmpty { self.goOn(after: was, song) }
                self.steer()
                if let p, !(p as NSDictionary).isEqual(to: self.peers) { self.peers = p }
                if let i, !(i as NSDictionary).isEqual(to: self.interfaces) { self.interfaces = i }
            }
        }
    }

    /// etad gets its queue when a song is started. When it ends, whatever stands below it in the playlist comes next: songs added meanwhile, or a list longer than etad takes.
    private func goOn(after was: [String: Any]?, _ song: Track?) {
        guard player == nil, stopped == nil, let was, was["state"] as? String == "playing", let at = was["position_s"] as? Double, let long = was["duration_s"] as? Double, long > 0, at > long - 3 else { return }   // not when it was stopped
        if let song, song.url.path == place?.path { place?.at = 0; keepPlace() }   // it ended by itself: the next time it starts anew
        guard starting == nil, let i = was["index"] as? Int, i > 0, i == queue.count, let last = tracks.firstIndex(where: { $0.id == queue[i - 1].id }),
              let next = tracks.indices.first(where: { $0 > last && tracks[$0].playable }) else { return }
        play(row: next)
    }

    /// A socket command; shows the error if it fails.
    func run(_ cmd: String) {
        if radio(cmd) { return }
        guard cmd.hasPrefix("play ") else { _ = sent(cmd); return }
        drop()
        if cmd == "play prev" { rings.jumped() }
        if cmd == "play next", let t = rings.current {
            let i = queue.firstIndex { $0.id == t.id }.map { $0 + 1 }, to = i.flatMap { $0 < queue.count ? queue[$0] : nil }
            if led, starting != nil || right(t) == t.id || to == nil {   // the player's own next song isn't the right one. This one is left anyway, so a new start costs nothing
                let row = below(t).flatMap { rings.on == nil || rings.finding == nil || rings.has(tracks[$0]) ? $0 : nil }, to = row.map { tracks[$0] }   // nil: its songs are still looked for, and start when they come
                if let row { go(row) } else { stop() }
                return rings.next(to: to)
            }
            rings.next(to: to)
        }
        if led { moving = sent(cmd, after: moving) } else { _ = sent(cmd) }   // in this order: a Next that is late would skip a song of the queue handed over after it
    }
    private func sent(_ cmd: String, after: Task<Void, Never>? = nil) -> Task<Void, Never> {
        Task.detached { [ask] in
            await after?.value
            let r = cmd.hasPrefix("play ") && Here.shared.device != nil ? Here.shared.ask(cmd) : ask(cmd)
            await MainActor.run {
                let e = r["error"] as? String ?? "failed"
                if r["ok"] as? Bool != true, cmd != "play stop" || !e.hasPrefix("nothing is playing") { self.message = "\(cmd): \(e)" }
                if r["ok"] as? Bool != true, cmd == "play next" { self.rings.jumped() }   // the same song plays on
                self.ticks = 0
                self.poll()
            }
        }
    }

    /// The saved playlist, showing as it is read: on a NAS thousands of files take minutes.
    // ponytail: one file after another, and a song played meanwhile queues only what shows; read several at once if that is too slow
    private func restore() {
        let paths = unread
        loading += 1
        restoring = Task.detached {
            var new: [Track] = [], done = 0, shown = Date()
            for (i, path) in paths.enumerated() where !Task.isCancelled {
                new += audioFiles([URL(fileURLWithPath: path)]).map(Track.init)
                guard i + 1 == paths.count || shown.timeIntervalSinceNow < -0.5 else { continue }
                let batch = new, n = i + 1 - done
                await MainActor.run { if !Task.isCancelled { self.tracks += batch; self.unread.removeFirst(n); self.found() } }
                (new, done, shown) = ([], i + 1, Date())
            }
            await MainActor.run { if !Task.isCancelled { self.loading -= 1; self.restoring = nil; self.found(end: true) } }
        }
    }

    func add(urls: [URL]) {
        loading += 1
        Task.detached {
            let new = audioFiles(urls).map(Track.init)
            await MainActor.run {
                self.tracks += new
                self.loading -= 1
                self.save()
            }
        }
    }

    /// Dropped on the playlist: all songs join it. Then `library` gets the folders they came from: the songs don't wait for it.
    func add(dropped urls: [URL], library: @escaping @MainActor ([URL]) -> Void) {
        loading += 1
        Task.detached {
            let (songs, folders, empty) = dropped(urls), new = songs.map(Track.init)
            await MainActor.run {
                self.tracks += new
                self.loading -= 1
                self.save()
                if !folders.isEmpty { library(folders) } else if !empty.isEmpty { self.message = Self.noMusic }
            }
        }
    }
    static let noMusic = "ETA Player found no music it can play in this folder."

    func remove(_ ids: Set<Track.ID>) {
        if ids.isEmpty { return }
        tracks.removeAll { ids.contains($0.id) }
        if led, let t = rings.current { owe(t) }
        save()
        rings.refill()
    }

    /// Takes a folder's songs off the playlist, also those still to be read: these would be waited for, on a NAS that is off for ever.
    func remove(folder: String) {
        func inside(_ path: String) -> Bool { path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") }
        remove(Set(tracks.filter { inside($0.url.path) }.map(\.id)))
        guard let old = restoring, unread.contains(where: inside) else { return }
        old.cancel(); loading -= 1   // it may hang in one of them
        unread.removeAll(where: inside)
        save()
        restore()
    }

    /// With the files still to be read: a change made meanwhile must not lose them.
    func save() { UserDefaults.standard.set(tracks.map(\.url.path) + unread, forKey: "playlist") }

    /// Play from this row, the last song from its place.
    func play(row: Int) {
        guard tracks.indices.contains(row) else { return }
        if starting?.id == tracks[row].id { return }   // a third click: it is on its way
        if starting == nil, radio == nil, let i = player?["index"] as? Int, queue.indices.contains(i - 1), queue[i - 1].id == tracks[row].id, paused || here != nil || status["state"] as? String == "STREAMING" {   // it plays already. Not if another computer took the receiver: etad's player says "playing" all the same, and only a new start takes it back
            asked += 1; stopped = nil; picked = false   // the last click counts: an album that is still being read doesn't come after it
            if paused { run("play resume") }
            return
        }
        guard tracks[row].playable else { message = "\(tracks[row].title): \(tracks[row].format)"; return }
        rings.jumped()
        go(row, at: startsAt(tracks[row]))
    }
    /// A song that isn't the radio's ends the radio.
    private func go(_ row: Int, at: Double = 0) {
        let t = tracks[row]
        if rings.on != nil, !rings.has(t) { rings.stop() }   // its songs leave the playlist: `row` may be another one now
        let (songs, start) = window(tracks.firstIndex { $0.id == t.id } ?? row)
        hand(songs, start, at: at)
    }
    /// etad takes up to 200 tracks: a window around this row. The playlist below a radio waits until that is stopped.
    private func window(_ row: Int) -> (songs: [Track], start: Int) {
        let lo = max(0, row - 50), end = max(rings.end ?? tracks.count, row + 1)
        let rows = Array(lo..<min(end, lo + 200)).filter { tracks[$0].playable || $0 == row }
        return (rows.map { tracks[$0] }, rows.firstIndex(of: row) ?? 0)
    }
    /// Gives the player a new queue. `files`: opened already; they are closed here if they aren't sent. `at`: what can't be wound, such as a damaged file, plays from its start: etad's status says so, and the place follows.
    private func hand(_ songs: [Track], _ start: Int, at: Double = 0, files: [(name: String, fd: Int32)]? = nil) {
        let urls = songs.map(\.url)
        drop()
        asked += 1; starting = songs[start]; stopped = nil; picked = false; hush()
        let mine = asked, send = send, ask = ask, here = here, moving = moving
        func started() {   // until then the old song plays, from the old queue
            queue = songs
            if status["player"] is [String: Any] { var pl = player!; pl["index"] = start + 1; pl["track"] = urls[start].lastPathComponent; pl["position_s"] = at; status["player"] = pl }
            if owed != nil { owed = right(songs[start]) }   // the radio may have found other songs since these were chosen
            if asked == mine { rings.heard(songs[start], nil) }
        }
        Task.detached {
            await moving?.value
            if here != nil {   // it opens them itself: it is this user's
                guard let t = await self.sending(mine, { let e = Here.shared.play(urls, start: start); if e == nil, at > 0 { _ = Here.shared.ask("play seek \(at)") }; return e }) else { return }   // in one go: a stop comes after both
                return await self.done(mine, t.value, started)
            }
            let files = files ?? Etad.opened(urls)
            guard let t = await self.sending(mine, { let e = send(files, start); if e == nil, at > 0 { _ = ask("play seek \(at)") }; return e }) else { return files.forEach { if $0.fd >= 0 { close($0.fd) } } }   // another song was asked for meanwhile
            await self.done(mine, t.value, started)
        }
    }
    /// Hands the song over, unless another was asked for or Stop was pressed. From here on a stop waits, and then stops it.
    func sending(_ mine: Int, _ job: @escaping @Sendable () -> String?) -> Task<String?, Never>? {
        guard asked == mine else { return nil }
        let t = Task.detached { job() }
        moving = Task { _ = await t.value }
        return t
    }
    /// `starting` ends when the status shows the song, so that Stop doesn't flicker.
    func done(_ mine: Int, _ e: String?, _ started: @MainActor () -> Void) async {
        given = mine
        if let e {
            message = e
            if asked == mine { if player == nil { stopped = starting }; rings.jumped(); if owed != nil { owed = playing?.id } }   // the old song plays on
        } else { started() }
        await poll()?.value
        if asked == mine { starting = nil }
    }

    // MARK: The playlist changes below the song that plays
    // The player can't add to its queue, and a new start plays a song from its beginning: so it gets a new queue when this song ends.

    /// This song's row. Taken off the playlist: that of the song before it in the queue, or -1, the top. Nil: it was never there.
    func spot(_ t: Track?) -> Int? {
        guard let t else { return nil }
        if let i = tracks.firstIndex(where: { $0.id == t.id }) { return i }
        if let i = queue.firstIndex(where: { $0.id == t.id }) { return queue[..<i].reversed().lazy.compactMap { s in self.tracks.firstIndex { $0.id == s.id } }.first ?? -1 }
        return tracks.firstIndex { $0.url == t.url }   // the last song, after a restart
    }
    /// The row that plays after this song.
    private func below(_ t: Track) -> Int? { spot(t).flatMap { at in tracks.indices.first { $0 > at && tracks[$0].playable } } }

    var led: Bool { rings.on != nil || owed != nil }
    /// The last song, from this one on, up to which the player's queue is as the playlist says. Nil: all of it is.
    private func right(_ t: Track) -> Track.ID? {
        guard let i = queue.firstIndex(where: { $0.id == t.id }), let at = spot(t) else { return t.id }
        let from = at + 1, rest = queue[(i + 1)...], rows = tracks[from..<max(rings.end ?? tracks.count, from)].lazy.filter(\.playable)
        let same = zip(rest, rows).prefix { $0.id == $1.id }.count
        return same == rest.count ? nil : queue[i + same].id
    }
    /// The songs below this one are other ones now.
    func owe(_ t: Track) { drop(); owed = starting == nil ? right(t) : t.id }
    private func drop() { handing?.cancel(); handing = nil }

    /// On each status: near the end of the last song that the player's queue is right for, makes the next ones ready.
    private func steer() {
        wake(led && player != nil && !paused)
        guard led, starting == nil, opening != asked, let t = playing, t.id == rings.hearing.id else { return }
        if let was = queue.firstIndex(where: { $0.id == owed }), let i = queue.firstIndex(where: { $0.id == t.id }), i > was {   // too late: the player has gone on to a song of the old queue
            rings.jumped()
            if let row = below(queue[was]) { owed = t.id; go(row) } else { stop(); stopped = queue[was] }
            return
        }
        owed = right(t)   // it may be another one after Previous
        guard led, handing == nil, t.id == owed || t.id == queue.last?.id, let i = player?["index"] as? Int, let left = Self.left(player, i), left < 20 else { return }
        let row = below(t)
        if rings.on != nil { guard let row, rings.has(tracks[row]) else { return } }   // it hasn't found more yet
        let (songs, start) = row.map(window) ?? ([], 0), mine = asked, local = here != nil, ask = ask, by = Date(timeIntervalSinceNow: left - 1)
        handing = Task.detached {
            let files = local ? [] : Etad.opened(songs.map(\.url))
            let first: Int = files.indices.first { $0 >= start && files[$0].fd >= 0 } ?? start   // one whose file has gone is passed over
            if !songs.isEmpty { Self.load(songs[first].url, by: by) }
            let ready = await Self.ending(i) { local ? Here.shared.state().player : ask("status")["player"] as? [String: Any] }
            let sent = await MainActor.run { () -> Bool in
                if Task.isCancelled { return false }
                self.handing = nil
                guard ready, self.asked == mine else { return false }
                if songs.isEmpty { self.stop(); self.place?.at = 0; self.keepPlace(); return false }   // the playlist's end: the next time the song starts anew
                self.hand(songs, first, files: local ? nil : files)
                self.rings.next(to: songs[first])
                return true
            }
            if !sent { files.forEach { if $0.fd >= 0 { close($0.fd) } } }
        }
    }
    /// How long the song at this place in the player's queue still plays. Nil: it doesn't.
    private nonisolated static func left(_ player: [String: Any]?, _ i: Int) -> Double? {
        guard let player, player["state"] as? String == "playing", player["index"] as? Int == i, let at = player["position_s"] as? Double, let long = player["duration_s"] as? Double, long > 0 else { return nil }
        return long - at
    }
    /// Waits for that song's end. False: it was paused, wound back or left.
    private nonisolated static func ending(_ i: Int, _ player: @Sendable () -> [String: Any]?) async -> Bool {
        while !Task.isCancelled, let left = left(player(), i), left < 21 {
            if left <= 0.3 { return true }
            try? await Task.sleep(for: .seconds(min(1, left - 0.25)))
        }
        return false
    }
    /// Reads up to 256 MB of a file, so that it is in memory when the player reads it.
    private nonisolated static func load(_ file: URL, by end: Date) {
        let fd = open(file.path, O_RDONLY), size = 1 << 20
        guard fd >= 0 else { return }
        defer { close(fd) }
        var bytes = [UInt8](repeating: 0, count: size), at = 0
        while at < 256 << 20, end.timeIntervalSinceNow > 0, !Task.isCancelled, case let n = pread(fd, &bytes, size, off_t(at)), n > 0 { at += n }
    }
    /// etad makes the sound, not this app: with no window in sight macOS would let it rest, and the next song came late.
    private func wake(_ on: Bool) {
        if on, awake == nil { awake = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "The next song of the radio") }
        if !on, let a = awake { awake = nil; ProcessInfo.processInfo.endActivity(a) }
    }

    /// An album from the library: it joins the end of the playlist, unless it is in there already, and plays.
    func play(album: [URL], from: Int) {
        func there() -> Int? { tracks.indices.first { tracks[$0...].prefix(album.count).map(\.url.path) == album.map(\.path) } }
        if let at = there() { return play(row: at + from) }
        if starting?.station != nil { hush() }   // one that plays goes on until the album does
        loading += 1; asked += 1; starting = nil; opening = asked   // the last click counts, also if its files are slow
        let mine = asked
        Task.detached {
            let new = sideBySide(album, Track.init)
            await MainActor.run {
                self.loading -= 1
                let at = there() ?? self.tracks.count   // clicked twice: it may have come meanwhile
                if at == self.tracks.count { self.tracks += new; self.save() }
                if self.asked == mine { self.opening = -1; self.play(row: at + from) }
            }
        }
    }

    /// The music stops first: the next output may be much louder.
    func playTo(_ d: Here.Device?) {
        let before = here
        here = d; hereVolume = -1; end()
        let last = moving
        moving = Task.detached { [ask] in
            await last?.value
            if before == nil { _ = ask("play stop") }
            Here.shared.choose(d)
            await self.poll()
        }
    }

    /// An output of this Mac is other programs' again. A song on its way doesn't start. `rest`: a station's Pause.
    func stop(rest: Bool = false) {
        end(); rests = rest
        moving = sent("play stop", after: moving)   // the next song waits for it
    }
    private func end() { remember(); status["player"] = nil; asked += 1; starting = nil; hush(); reach(); drop(); owed = nil; wake(false) }
    /// Stop, for when ETA Player quits: comes back once the output is given back, or after `limit` seconds.
    func stop(within limit: Double) async {
        stop()
        let last = moving
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            var over = false
            @MainActor func done() { if !over { over = true; c.resume() } }
            Task { await last?.value; done() }
            Task { try? await Task.sleep(for: .seconds(limit)); done() }
        }
    }
    private func remember() { if let t = starting ?? playing { stopped = t } }
    /// The station is over, if one is on. A second process that still waits for its sound sees the pipe go.
    func hush() { radio?.stream.stop(); radio?.dir.map { try? FileManager.default.removeItem(at: $0) }; radio = nil; waiting = false }

    func playPause(selected: Int?) {
        if player != nil { return run("play toggle") }
        if busy { return }
        if selected == nil || !picked, let t = stopped ?? last {   // what the player shows
            if let s = t.station { return play(s) }
            if !tracks.contains(where: { $0.id == t.id }) { return again(t) }
        }
        play(row: next(selected))
    }
    /// The last song, when it isn't in the playlist as the same row: after a restart, or taken off it.
    private func again(_ t: Track) {
        let path = t.url.path
        if let i = tracks.firstIndex(where: { $0.url.path == path }) { return play(row: i) }
        if unread.contains(path) { asked += 1; opening = asked; wanted = path; return }
        asked += 1; opening = asked
        let mine = asked
        Task.detached {
            let there = access(path, F_OK) == 0
            await MainActor.run {
                guard self.asked == mine else { return }
                self.opening = -1; self.away = !there
                if there { self.play(album: [t.url], from: 0) } else { self.message = "\(t.title) can't be reached. Connect the disk it is on, then press Play again." }
            }
        }
    }
    /// The song Play waits for may have been read by now. `end`: the whole playlist was, so its file isn't there.
    private func found(end: Bool = false) {
        guard let path = wanted, opening == asked else { wanted = nil; return }
        if let i = tracks.firstIndex(where: { $0.url.path == path }) { wanted = nil; opening = -1; play(row: i) } else if end { wanted = nil; opening = -1; if let t = last { again(t) } }
    }
    /// What Play starts when nothing plays. The selected row may be the one a double-click began with, songs ago.
    func next(_ selected: Int?) -> Int {
        let again = tracks.firstIndex { $0.id == (stopped ?? last)?.id }
        return (again == nil || picked ? selected : nil) ?? again ?? tracks.firstIndex { $0.playable } ?? 0
    }
}

// MARK: - Views

/// The second click of a double-click, on what the first one put there. (Only a mouse's event has a count.)
@MainActor var secondClick: Bool { NSApp.currentEvent.map { [.leftMouseDown, .leftMouseUp].contains($0.type) && $0.clickCount > 1 } ?? false }

/// The app, or its second process, which has the sound of one of this Mac's outputs (Output.c).
@main enum Start {
    @MainActor static func main() {
        let a = CommandLine.arguments
        if a.count == 3, a[1] == "--play-here" { exit(out_process(a[2])) }
        NSWindow.allowsAutomaticWindowTabbing = false   // one window: the + of its tabs would make another
        forget()
        ETAPlayerApp.main()
    }

    /// What the widget and the small player of 2.6.0 and before left behind. Each launch: once it is gone, nothing happens.
    static func forget() {
        for k in ["smallPlayerFolded", "smallPlayerAt"] { UserDefaults.standard.removeObject(forKey: k) }
        let old = NSHomeDirectory() + "/Library/Application Support/ETA Player"
        try? FileManager.default.removeItem(atPath: old + "/widget.json")
        rmdir(old)   // only when nothing else is in it
    }
}

struct ETAPlayerApp: App {
    @NSApplicationDelegateAdaptor private var quit: Quit
    @StateObject private var parts = SystemParts()   // Install.swift: the driver and etad this app carries

    @StateObject private var update = PlayerUpdate()   // CheckUpdate.swift
    @AppStorage("albumArt") private var art = true

    var body: some Scene {
        WindowGroup("ETA Player") { ContentView(parts: parts) }.defaultSize(width: 1240, height: 760)
            .windowToolbarStyle(.unified(showsTitle: false))
            .commands {
                CommandGroup(replacing: .newItem) {   // one window. When it was closed, macOS opens it again, as after a click in the Dock
                    Button("Show Window") { NSWorkspace.shared.open(Bundle.main.bundleURL) }.keyboardShortcut("n")
                }
                CommandGroup(before: .toolbar) { Toggle("Show Album Art", isOn: $art); MenuBarToggle() }   // the View menu
                CommandGroup(after: .appInfo) {
                    Button("Check for Updates…") { update.check() }.disabled(update.busy || parts.busy)
                    Button("Uninstall ETA…") { parts.uninstall() }.disabled(parts.busy)
                }
            }
    }
}

/// Quitting stops the music, also on a receiver, and waits until the output is given back.
@MainActor final class Quit: NSObject, NSApplicationDelegate {
    private var going = false
    func applicationDidFinishLaunching(_ n: Notification) { MenuBarItem.shared.stats = ListeningLogStats.shared; MenuBarItem.shared.show() }
    func applicationShouldTerminate(_ a: NSApplication) -> NSApplication.TerminateReply {
        if going { return .terminateLater }
        guard Player.shared.busy else { return .terminateNow }
        going = true
        Task { await Player.shared.stop(within: 4); a.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}

/// Says when the window it is in is closed: not when it is minimised.
struct Closed: NSViewRepresentable {
    let then: () -> Void
    func makeNSView(context: Context) -> Spot { Spot() }
    func updateNSView(_ v: Spot, context: Context) { v.then = then }

    final class Spot: NSView {
        var then: () -> Void = {}
        private var seen: AnyCancellable?
        override func viewDidMoveToWindow() {
            guard let window else { return }   // kept when it leaves: closing may take the views away first
            MenuBarItem.shared.window = window
            seen = NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window).sink { [weak self] _ in MenuBarItem.shared.gone = true; self?.then() }
        }
    }
}

struct ContentView: View {
    @ObservedObject var parts: SystemParts
    @ObservedObject private var p = Player.shared
    @State private var sel = Set<Track.ID>()
    @State private var began = false
    @State private var dropping = false
    @State private var updating = false     // the receiver's update window (UpdateReceiver.swift)
    @State private var updateFile: URL?
    @State private var finding = false      // what the search finds, below its field in the bar (eta-library)
    @State private var fieldEnd: CGFloat = 0   // from there to the window's right edge
    @State private var hue: Double? = Wash.eta   // of the selected album, or in the playlist of the playing one: for what opens out of the bar
    @State private var width: CGFloat = 0   // the window's
    @State private var height: CGFloat = 0   // without the bar
    @State private var phone = false        // the iPhone remote (Remote.swift)
    @Environment(\.colorScheme) private var scheme
    @State private var panel = false
    @State private var folded = true   // its icons are in the bar
    @State private var room: CGFloat = 0   // the receiver's place in the bar: 0 as wide as its icons, 1 as wide as the receiver
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var over = false   // the mouse, over the icons in the bar
    @State private var scrollBar: CGFloat = 0   // the ✕ keeps clear of it
    @AppStorage("albumArt") private var art = true
    @AppStorage("showsLibrary") private var browsing = false   // the library's covers in place of the playlist (eta-library)
    @AppStorage("showsRadio") private var radio = false   // stations in place of the playlist (eta-radio)
    @StateObject private var library = MusicLibrary()

    var selectedRow: Int? { p.tracks.firstIndex { sel.contains($0.id) } }

    var body: some View {
        Group {
            beside
        }
        .frame(minWidth: 1178, minHeight: 560)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in parts.refresh() }
        .alert("ETA", isPresented: Binding(get: { p.message != nil }, set: { if !$0 { p.message = nil } })) {
            Button("OK") { p.message = nil }
        } message: { Text(p.message ?? "") }
        .onChange(of: p.player == nil || p.paused ? nil : Set(p.tracks.map(\.url.path)), initial: true) { library.playing = $1 }   // the covers of other albums are looked at later
        .onChange(of: current.map { MusicLibrary.Now(path: $0.url.path, paused: p.paused) }, initial: true) { library.now = $1 }
        .onChange(of: sel) { p.picked = true }
        .onChange(of: p.stopped?.id) { if $1 != nil, !p.picked { sel = [] } }   // a click on the row that was selected long ago has to count too
        .onAppear { Remote.shared.p = p; Remote.shared.shelf.library = library; MediaKeys.shared.p = p; ListeningLog.shared.follow(p); begin() }
        .task(id: p.last?.url) { await Cover.keep(p.last?.station == nil ? p.last?.url : nil) }
        .background { Closed { if p.busy { p.stop() } } }
        .sheet(isPresented: $updating) { UpdateReceiver(p: p, file: $updateFile) }
    }

    /// The window opens with the covers, and the album that played last in the middle.
    func begin() {
        if began { return }
        began = true
        library.start(at: p.shown.flatMap { $0.station == nil ? $0.url.path : nil })
        if p.shown != nil, !library.folders.isEmpty { browsing = true; radio = false }
    }

    /// The playing album and the songs on its colour, the player and the receiver floating over them.
    var beside: some View {
        VStack(spacing: 0) {
            if parts.shows { InstallBanner(parts: parts) }
            Group { if browsing { covers } else if radio { stations } else { playlist } }
                .scrollIndicators(folded ? .automatic : .never)   // one scroll bar at a time: the receiver's own
                .overlay(alignment: .topTrailing) { if !folded { receiver } }
        }
        .overlay(alignment: .topTrailing) {   // what they stand for, below the bar
            if over, !panel, p.here == nil { EtaPanel(p: p, tag: true).padding(.top, 6).padding(.trailing, 8).allowsHitTesting(false).transition(.opacity) }
        }
        .overlay(alignment: .topTrailing) { if finding { finds } }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { width = $0.width; height = $0.height }
        .onChange(of: browsing) { finding = false; if $1 { radio = false } }
        .overlay { DSPOver(p: p, wide: crossWide, end: fieldEnd, tint: Color(hue: hue ?? 0, saturation: hue == nil ? 0 : scheme == .dark ? 0.65 : 0.75, brightness: scheme == .dark ? 0.88 : 0.55), floor: floor) }
        .task(id: browsing ? library.front : art ? p.shown?.url : nil) { let found = await Wash.hue(of: browsing ? library.front : art ? p.shown?.url : nil); if !Task.isCancelled { withAnimation(still ? nil : .easeInOut(duration: 0.8)) { hue = found } } }
        .onReceive(Crossfeed.shared.$open) { if $0 { finding = false; if panel { show(false) } } }   // one at a time
        .animation(.easeOut(duration: 0.15), value: over)
        .navigationTitle("")
        .background { Wash(url: art ? p.shown?.url : nil) }
        .background { BarClick { if folded, browsing || !p.tracks.isEmpty { toCovers() } } }
        .toolbar { bar }
        .toolbarBackground(.hidden, for: .windowToolbar)
    }

    /// What the search finds. A click beside it closes it; the filter stays in the bar.
    var finds: some View {
        let there = Set(p.tracks.map(\.url.path))
        return ZStack(alignment: .topTrailing) {
            Color.clear.contentShape(Rectangle()).onTapGesture { finding = false }.accessibilityHidden(true)
            Button("Close") { finding = false }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)   // Escape, wherever the keyboard is
            SearchBubble(library: library, has: { there.contains($0.path) }, add: { p.add(urls: $0) }) { finding = false; library.show($0.id); browsing = true }
                .modifier(OnFloor(floor: floor, round: 22)).padding(.trailing, fieldEnd).padding(.top, 6)
        }.transition(.opacity)
    }

    /// The library, above the player. The receiver floats over it, as over the songs: opening it moves nothing.
    var covers: some View {
        LibraryView(library: library, play: { p.play(album: $0, from: $1) }, drop: drop, removed: { p.remove(folder: $0) }, field: false, covered: finding)
            .modifier(Edges(player: NowPlaying(p: p, track: p.shown, selected: nil, show: toPlaying).modifier(OddLine(library: library, ground: AnyView(Ground(p: p))))))
    }

    /// The receiver: glass over the songs' right end, as tall as what it shows, so that nothing behind it moves. It ends above the player.
    var receiver: some View {
        Grow(open: panel, still: still, away: { show(false) }, done: { folded = !panel }) {
            VStack(spacing: 0) {
                if p.here == nil {
                    EtaPanel(p: p, pairedRow: { AnyView(CheckUpdate(p: p, name: $0, caption: $1, toggle: $2)) }, sidebar: true).scrollContentBackground(.hidden).modifier(Bar(width: $scrollBar))
                    SwitchToODE(p: p)
                } else { HereCard(p: p).onAppear { scrollBar = 0 } }
                PlayTo(p: p)
            }
                .modifier(OnFloor(floor: floor))
        }
        .frame(width: 350 + 40).padding(.top, parts.shows ? 8 : -44).padding(.bottom, 92)   // 20 on each side for the shadow; up to the window's top
    }

    /// The bar goes along: its other buttons glide as the receiver grows and shrinks.
    func show(_ on: Bool) {
        panel = on; if on { folded = false; finding = false; Crossfeed.shared.open = false }
        withAnimation(still ? nil : .timingCurve(0.4, 0, 0.2, 1, duration: growTime)) { room = on ? 1 : 0 }
    }

    var current: Track? { p.playing }

    /// The window's colour, for what lies on it.
    private var floor: Color { Wash.colour(hue, dark: scheme == .dark) }

    /// How wide crossfeed's window is: its drawing grows with it, and all of it stays above the player.
    private var crossWide: CGFloat { max(300, min(480, (height - 380) / 0.5 + 52)) }   // 380: all but the drawing, 288, and the player with what lies between them

    private var search: some View {
        SearchBar(library: library, open: Binding { finding } set: { if $0 { show(false); Crossfeed.shared.open = false }; finding = $0 }, room: width - 748 - (panel ? 430 : 210))
    }

    /// The search, DSP and the More menu in one glass: open, the field grows between the first two.
    private var buttons: some View {
        HStack(spacing: 4) {
            search
            DSPButton(p: p)
            if p.loading > 0, !browsing || library.doing == nil { ProgressView().controlSize(.small).padding(.leading, 10) }   // clear of the glass's round end; LibraryFolders has its own, and one is enough
            Group {   // one More menu; over the library it starts with the folders
                if browsing { LibraryFolders(library: library, more: AnyView(Group { TidyItem(library: library, ground: AnyView(Ground(p: p))); Section { more } })) { p.remove(folder: $0) } }
                else { Menu { more } label: { Label("More", systemImage: "ellipsis") } }
            }.menuIndicator(.hidden).popover(isPresented: $phone) { RemoteView(r: .shared) }
        }.background { End { fieldEnd = $0 - 4 } }.padding(.horizontal, 4).modifier(Pill())   // 4: to the glass's end
    }

    /// In every mode. From an open album, the playlist or the radio a click on an order leads to the covers in that order. Beside them, whether all editions of an album are one: a click there stays where you are. 46 wide with the room between: 1178 is 702 for the bar, that and 430 for the receiver.
    private var orders: some View {
        let away = !browsing || library.opened != nil
        return HStack(spacing: 12) { OrderSlider(away: away) { if away { toCovers() } }; EditionsButton(on: $library.editions) }
    }

    @ToolbarContentBuilder var bar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Picker("Show", selection: Binding(get: { browsing }, set: { if $0, browsing { if !secondClick { toCovers() } } else { browsing = $0; if !$0 { radio = secondClick } } })) {   // a click on Playlist always shows the playlist, a double-click the radio. A click on Library, with an album open, leads back to the covers; not the second of a double-click on Library
                Text("Playlist").tag(false); Text("Library").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
        }
        if #available(macOS 26, *) { ToolbarItem(placement: .navigation) { orders }.sharedBackgroundVisibility(.hidden) } else { ToolbarItem(placement: .navigation) { orders.padding(.leading, 10) } }   // without glass the bar leaves no room between the two
        ToolbarItem(placement: .principal) { Spacer() }   // the buttons to the right
        if #available(macOS 26, *) {
            ToolbarItem(placement: .primaryAction) { buttons }.sharedBackgroundVisibility(.hidden)   // its own glass grows with the field
        } else {
            ToolbarItem(placement: .primaryAction) { buttons }
        }
        if #available(macOS 26, *) {
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) { way }.sharedBackgroundVisibility(folded ? .automatic : .hidden)
        } else { ToolbarItem(placement: .primaryAction) { way } }
    }

    /// What More has over the playlist and the library alike.
    @ViewBuilder var more: some View {
        Button("Add Music…") { addWithPanel() }
        if Remote.used { Button("iPhone Remote…") { phone = true } }
        Toggle("Show Album Art", isOn: $art)
        MenuBarToggle()
        Button("DSP…") { Crossfeed.shared.open = true }.disabled(p.here == nil && !(p.status["crossfeed"] is String))
        ListeningLogMenu()
    }

    /// The way to the DAC: its icons are here or in the receiver, never in both. Open, it is as wide as the receiver, so that the other buttons move to its left.
    @ViewBuilder var way: some View {
        if folded {
            if let d = p.here { Button { show(true) } label: { HerePill(name: d.name) }.buttonStyle(.plain).help("Music plays on \(d.name)") }
            else { EtaPanel(p: p, pill: { show(true) }, over: $over).accessibilityHint("Shows the receiver's settings") }
        }
        else {
            Button { show(false) } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28).contentShape(Circle()) }
                .buttonStyle(.plain).modifier(Round()).help("Close the settings").accessibilityLabel("Close Settings").padding(.trailing, 20 + scrollBar)
                .modifier(Room(room: room, icons: Group { if let d = p.here { HerePill(name: d.name) } else { EtaPanel(p: p, pill: {}) } }))
        }
    }

    /// Radio, in the playlist's place.
    var stations: some View {
        RadioView(now: p.starting?.station ?? current?.station, song: p.song, busy: p.starting?.station != nil || p.waiting, play: { p.play($0) }, stop: { p.stop() })
            .modifier(Edges(player: NowPlaying(p: p, track: p.shown, selected: nil, show: toPlaying)))
    }

    /// The album at the top: the one that plays or played last, else the first in the list.
    var top: Track? { p.shown.flatMap { t in t.station == nil && (p.player != nil || p.tracks.contains { $0.url == t.url }) ? t : nil } ?? p.tracks.first }

    /// The top album, large: its cover, name and artist, what it is made of, and the button to play it.
    func header(_ t: Track) -> some View {
        let artists = Set(p.tracks.filter { $0.album == t.album }.map(\.artist))
        let playing = p.player != nil && !p.paused
        return HStack(spacing: 32) {
            if art { CoverView(url: t.url, side: 230).shadow(color: .black.opacity(0.35), radius: 14, y: 8).onTapGesture {} }
            VStack(alignment: .leading, spacing: 4) {
                Group {   // a click beside these leads to the library, one on them doesn't
                    Text(t.album.isEmpty ? t.title : t.album).font(.system(size: 28, weight: .bold)).lineLimit(3)
                    Button(artists.count == 1 ? t.artist : "Various Artists") { if library.show(artist: artists.count == 1 ? t.artist : "Various Artists") { browsing = true } }
                        .buttonStyle(.plain).help("Show only this artist in the library").font(.system(size: 24)).lineLimit(1)
                    Text(t.format).font(.callout.weight(.semibold)).foregroundStyle(.secondary)
                }.onTapGesture {}
                HStack(spacing: 12) {
                    Button { p.playPause(selected: selectedRow) } label: {
                        Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill").font(.title3.weight(.semibold))
                            .foregroundStyle(scheme == .dark ? .black : .white).frame(width: 130, height: 36).background(.primary, in: Capsule())
                    }
                    Button { addWithPanel() } label: {
                        Image(systemName: "plus").font(.title3.weight(.semibold)).frame(width: 36, height: 36).background(.primary.opacity(0.12), in: Circle())
                    }.help("Add files or folders").accessibilityLabel("Add Music")
                }.buttonStyle(.plain).padding(.top, 24)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 28).padding(.vertical, 16).contentShape(Rectangle()).onTapGesture { toCovers() }
    }

    /// A click on empty space: from the playlist or an open album to the library's covers.
    func toCovers() { withAnimation(browsing && !still ? .easeOut(duration: 0.2) : nil) { library.toCovers() }; browsing = true }

    /// From the song that plays, or played last, to its album in the library; nil if it isn't there.
    var toPlaying: (() -> Void)? {
        guard let song = p.shown?.url.path, library.album(with: song) != nil else { return nil }
        return { if library.show(song: song) { browsing = true } }
    }

    /// One song. An album alone has numbers, a mixed list the covers and the albums.
    func row(_ i: Int, _ t: Track, mixed: Bool) -> some View {
        let now = t.id == current?.id
        return HStack(spacing: 14) {
            Group {
                if now { Image(systemName: p.paused ? "pause.fill" : "speaker.wave.2.fill").accessibilityLabel(p.paused ? "Paused" : "Playing") } else { Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary) }
            }.frame(width: 26)
            if mixed && art { CoverView(url: t.url, side: 40) }
            VStack(alignment: .leading, spacing: 1) {
                Text(t.title).fontWeight(now ? .semibold : .regular).foregroundStyle(t.playable ? .primary : .secondary)
                if mixed && !t.artist.isEmpty { Text(t.artist).font(.callout).foregroundStyle(.secondary) }
            }.frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
            if mixed { Text(t.album).foregroundStyle(.secondary).frame(maxWidth: 190, alignment: .leading) }
            Text(t.format).foregroundStyle(t.playable ? .secondary : .tertiary).frame(width: 92, alignment: .leading)
            Text(mmss(t.seconds)).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
            Menu { actions([t.id]) } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
        }.lineLimit(1).frame(minHeight: mixed ? 52 : 42)
    }

    @ViewBuilder func actions(_ ids: Set<Track.ID>) -> some View {
        Button("Play") { play(ids) }
        Button("Remove from Playlist") { p.remove(ids) }
    }

    func play(_ ids: Set<Track.ID>) { if let r = p.tracks.firstIndex(where: { ids.contains($0.id) }) { p.play(row: r) } }

    private let side = EdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 28)

    var playlist: some View {
        let mixed = Set(p.tracks.map(\.album)).count > 1
        return List(selection: $sel) {
            if let top { header(top).listRowSeparator(.hidden).selectionDisabled().listRowInsets(EdgeInsets()) }
            ForEach(Array(p.tracks.enumerated()), id: \.element.id) { row($0.offset, $0.element, mixed: mixed).listRowInsets(side) }
            if !p.tracks.isEmpty {
                Text("\(p.tracks.count) song\(p.tracks.count == 1 ? "" : "s"), \(Int(p.tracks.map(\.seconds).reduce(0, +) / 60)) minutes")
                    .foregroundStyle(.secondary).padding(.vertical, 16).listRowSeparator(.hidden).selectionDisabled().listRowInsets(side)
            }
        }
        .listStyle(.inset).scrollContentBackground(.hidden)
        .modifier(Edges(player: NowPlaying(p: p, track: p.shown, selected: selectedRow, show: toPlaying)))
        .contextMenu(forSelectionType: Track.ID.self) { actions($0) } primaryAction: { play($0) }   // double-click
        .onDeleteCommand { p.remove(sel) }
        .dropDestination(for: URL.self) { u, _ in dropOnPlaylist(u); return true } isTargeted: { dropping = $0 }
        .overlay {
            if p.tracks.isEmpty && p.loading > 0 { ProgressView("Loading playlist…") } else if p.tracks.isEmpty {
                ContentUnavailableView("Drop music here", systemImage: "music.note.list",
                                       description: Text("Add songs or whole folders.\nETA Player plays FLAC, ALAC, WAV, AIFF, CAF, MP3, AAC and WMA. DSF and DFF are in beta."))
            }
        }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 8).stroke(.tint, lineWidth: 3).padding(4) } }
    }

    /// Dropped on the playlist, or chosen with Add Music: all of it joins the playlist, which stays in view. Folders join the library too, which reads them in the background.
    func dropOnPlaylist(_ urls: [URL]) {
        if urls.contains(where: { $0.isFileURL && $0.pathExtension.lowercased() == "update" }) { return drop(urls) }   // for the receiver
        p.add(dropped: urls.filter(\.isFileURL)) { library.add($0) }
    }

    /// Dropped on the library: files join the playlist. Folders join the library: one album shows there, several are a playlist too.
    func drop(_ urls: [URL]) {
        let urls = urls.filter(\.isFileURL)
        if let u = urls.first(where: { $0.pathExtension.lowercased() == "update" }) { updateFile = u; updating = true; return }
        let dirs = urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }, files = urls.filter { !dirs.contains($0) }
        if !files.isEmpty { p.add(urls: files); browsing = false }
        guard !dirs.isEmpty else { return }
        p.loading += 1
        Task {
            let (new, albums) = await Task.detached {
                let t = audioFiles(dirs.map { d in realpath(d.path, nil).map { p in defer { free(p) }; return URL(fileURLWithPath: String(cString: p)) } ?? d }).map(Track.init)   // as the library names them
                var ids = Set<Album.ID>()
                for t in t where t.format != "unreadable" && ids.count < 2 { ids.insert(await LibrarySong.read(t.url, changed: 0).albumID) }
                return (t, ids)
            }.value
            p.loading -= 1
            guard !new.isEmpty else { p.message = Player.noMusic; return }
            library.add(dirs)
            if albums.count == 1, files.isEmpty { library.show(albums.first!); browsing = true } else { p.tracks += new; p.save(); browsing = false }
        }
    }

    func addWithPanel() {
        let o = NSOpenPanel()
        o.allowsMultipleSelection = true
        o.canChooseDirectories = true
        if o.runModal() == .OK { browsing = false; radio = false; dropOnPlaylist(o.urls) }
    }
}

/// ETA's driver and service: install them (first launch), update them (a newer ETA Player), or move
/// the app to Applications first (opened from the DMG).
struct InstallBanner: View {
    @ObservedObject var parts: SystemParts

    var body: some View {
        let (title, text): (String, String) = switch parts.state {
        case .ok: ("Something went wrong", parts.error ?? "")   // all files are there, and still
        case .notInApplications: ("Move ETA Player to Applications",
                                  "Drag ETA Player from the disk image to the Applications folder. Then open it from there.")
        case .newerInstalled: ("This copy of ETA Player is too old",
                               "This Mac has newer ETA software. Open the newer ETA Player, or download the latest one. Then delete this copy.")
        case .outdated: ("Finish updating ETA",
                         "Press Update, then enter your Mac's password. The sound stops for a moment. Your pairing and settings stay.")
        default: ("Finish installing ETA",
                  "Press Install, then enter your Mac's password. The sound stops for a moment. This adds an ETA output to Sound settings, a background service, and the eta and eta-tui commands.")
        }
        HStack(alignment: .top, spacing: 12) {
            Tile(icon: "arrow.down")
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if parts.state != .ok, let e = parts.error { Text(e).font(.caption).foregroundStyle(.red) }
            }
            Spacer()
            if parts.state == .ok { Button("OK") { parts.error = nil } }
            if parts.state == .missing || parts.state == .outdated {
                if parts.busy { ProgressView().controlSize(.small) }
                Button(parts.state == .outdated ? "Update" : "Install") { parts.install() }
                    .buttonStyle(.borderedProminent).disabled(parts.busy)
            }
        }
        .padding(14)
        .background(Color.accentColor.opacity(0.10))
    }
}

/// A track's cover, or a note where it has none.
struct CoverView: View {
    let url: URL?, side: CGFloat
    @State private var image: NSImage?
    @State private var turn = 0   // one more when covers have changed

    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable().scaledToFill() } else {
                Rectangle().fill(.quaternary)
                Image(systemName: "music.note").font(.system(size: side * 0.42)).foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side).clipped()   // square corners: album art is square
        .accessibilityHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: Cover.changed)) { _ in turn += 1 }
        .task(id: "\(turn) \(url?.path ?? "")") { if let url { image = side > 80 ? await Cover.large(url) : await Cover.of(url) } else { image = nil } }
    }
}

/// The player's glass, as macOS draws it. Solid where there is none.
struct Floating<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        if #available(macOS 26, *) { content.glassEffect(.regular, in: shape) } else {   // its rim, its shadow and Reduce Transparency are macOS's
            content.background(dark ? Color(white: 0.2) : .white, in: shape)
                .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.3 : 0.9), .white.opacity(dark ? 0.08 : 0.4)], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false) }
                .shadow(color: .black.opacity(dark ? 0.4 : 0.2), radius: 16, y: 6)
        }
    }
}

extension Floating where S == Capsule { init() { shape = Capsule() } }

/// The player over the end of a list. With glass, macOS fades what scrolls under it and under the window's bar, which has no ground of its own.
struct Edges<Player: View>: ViewModifier {
    let player: Player
    private var placed: some View { player.padding(.horizontal, 28).padding(.bottom, 16) }
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.safeAreaBar(edge: .top, spacing: 0) { Color.white.opacity(0.02).frame(height: 1).accessibilityHidden(true) }   // it only asks for the fade: macOS draws none for an empty bar
                .safeAreaBar(edge: .bottom) { placed }.scrollEdgeEffectStyle(.soft, for: .vertical)
        } else { content.safeAreaInset(edge: .bottom) { placed } }
    }
}

/// How wide the scroll bar is that stays beside a list (with a mouse, or set to always), 0 without one.
struct Bar: ViewModifier {
    @Binding var width: CGFloat
    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.onScrollGeometryChange(for: Bool.self) { $0.contentSize.height + $0.contentInsets.top + $0.contentInsets.bottom > $0.containerSize.height + 1 } action: { _, long in set(long) }
        } else { content.background { ScrollSize { rows, list in set(rows > list + 1) } } }
    }
    private func set(_ long: Bool) {
        let w = long && NSScroller.preferredScrollerStyle == .legacy ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0
        if width != w { width = w }
    }
}

/// How long the receiver takes to open and to close, in seconds.
private let growTime = 0.28

/// The receiver's place in the bar, laid out anew for every picture on the way, so that the buttons beside it glide. Near its small end the icons fade in, where the receiver fades out.
struct Room<Icons: View>: ViewModifier, Animatable {
    var room: CGFloat
    let icons: Icons
    var animatableData: CGFloat { get { room } set { room = newValue } }
    func body(content: Content) -> some View {
        content.opacity(Double(room) * 2 - 1).frame(width: 140 + (364 - 140) * room, alignment: .trailing)
            .overlay(alignment: .trailing) { icons.opacity(0.87).fixedSize().modifier(Pill()).padding(.trailing, 4).opacity(1.2 - Double(room) * 6).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

/// Says how far its right end is from the window's. In full screen the bar is a window of its own, as wide.
struct End: NSViewRepresentable {
    let says: (CGFloat) -> Void
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        for t in [0, 0.4] { DispatchQueue.main.asyncAfter(deadline: .now() + t) { if let w = v.window { let d = w.frame.width - v.convert(v.bounds, to: nil).maxX; if abs(d - context.coordinator.at) > 0.5 { context.coordinator.at = d; says(d) } } } }   // again once the receiver has closed
    }
    func makeCoordinator() -> At { At() }
    final class At { var at: CGFloat = -1 }
}

/// Glass like that of the bar's other buttons.
struct Round: ViewModifier {
    func body(content: Content) -> some View { if #available(macOS 26, *) { content.glassEffect(.regular.interactive(), in: .circle) } else { content } }
}

/// The receiver growing out of its three icons in the bar, and back. Its layer is moved, scaled and cut by macOS: nothing is laid out or drawn again on the way.
struct Grow<Content: View>: NSViewRepresentable {
    let open: Bool, still: Bool, away: () -> Void, done: () -> Void
    @ViewBuilder let content: Content

    func makeNSView(context: Context) -> Host { let v = Host(rootView: AnyView(EmptyView())); v.safeAreaRegions = []; v.sizingOptions = []; v.wantsLayer = true; return v }
    func updateNSView(_ v: Host, context: Context) {
        v.rootView = AnyView(VStack(spacing: 0) {
            content.padding(.horizontal, 20).onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak v] in v?.tall = $0 }
            Spacer(minLength: 0)
        })
        v.away = away
        v.done = done
        v.show(open, still: still)
    }

    final class Host: NSHostingView<AnyView> {
        var tall: CGFloat = 0, away: () -> Void = {}, done: () -> Void = {}
        private var open = false, growing = false, clicks: Any?, resized: AnyCancellable?

        /// Below the receiver the songs get the mouse.
        override func hitTest(_ p: NSPoint) -> NSView? {
            open && holds(convert(p, from: superview)) ? super.hitTest(p) : nil
        }
        private func holds(_ q: NSPoint) -> Bool { (isFlipped ? q.y : bounds.height - q.y) <= tall && q.x >= 20 && q.x <= bounds.width - 20 }

        /// A click elsewhere in the window closes it, and still does what it is for. Its own pop-ups are other windows.
        private func watch() {
            clicks.map(NSEvent.removeMonitor); clicks = nil
            guard open else { return }
            clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
                if let self, let w = window, e.window === w, !holds(convert(e.locationInWindow, from: nil)) { away() }
                return e
            }
        }
        override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); if window == nil { clicks.map(NSEvent.removeMonitor); clicks = nil } }

        func show(_ on: Bool, still: Bool) {
            if on == open { return }
            open = on; watch()
            if on { resized = nil; alphaValue = 1 }
            if still { if !on { DispatchQueue.main.async { self.gone() } }; return }
            if on { growing = true; alphaValue = 0; needsLayout = true } else { run(false) }
        }
        /// Closed: it can be taken away, but not while the window is being resized, which a click on the window's edge starts: macOS crashes when a list goes then.
        private func gone() {
            guard !open else { return }
            guard let window, window.inLiveResize else { return done() }
            alphaValue = 0
            resized = NotificationCenter.default.publisher(for: NSWindow.didEndLiveResizeNotification, object: window).first()
                .receive(on: DispatchQueue.main).sink { [weak self] _ in self?.gone() }   // a turn later, when the list knows it too
        }
        override func layout() {
            super.layout()
            if growing, bounds.height > 0, window != nil { growing = false; DispatchQueue.main.async { self.alphaValue = 1; self.run(true) } }
        }

        private func run(_ on: Bool) {
            guard let layer else { return on ? done() : gone() }
            let up = !layer.contentsAreFlipped(), H = bounds.height, h = max(tall, 100)
            func rect(_ r: CGRect) -> CGRect { up ? CGRect(x: r.minX, y: H - r.maxY, width: r.width, height: r.height) : r }
            let s: CGFloat = 0.48, from = CGPoint(x: 195, y: H - 43), to = CGPoint(x: 314, y: H - 18)   // the middle icon, here and in the bar, from the bottom up
            var small = CATransform3DMakeTranslation(to.x - s * from.x, to.y - s * from.y, 0); small = CATransform3DScale(small, s, s, 1)
            let mask = CAShapeLayer()
            let cut = CGPath(roundedRect: rect(CGRect(x: 20, y: 0, width: 350, height: h)), cornerWidth: 20, cornerHeight: 20, transform: nil)   // without its shadow: round corners while it is cut
            let row = CGPath(roundedRect: rect(CGRect(x: 20, y: 14, width: 350, height: 58)), cornerWidth: 29, cornerHeight: 29, transform: nil)
            let all = CGPath(roundedRect: rect(CGRect(x: 0, y: -20, width: 390, height: h + 40)), cornerWidth: 20, cornerHeight: 20, transform: nil)
            CATransaction.begin()
            CATransaction.setAnimationDuration(growTime); CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(controlPoints: 0.4, 0, 0.2, 1))
            CATransaction.setCompletionBlock { [weak self] in
                guard let self else { return }
                if self.open == on { layer.mask = nil; if !on { self.gone() } }   // else it already goes the other way
            }
            func go(_ l: CALayer, _ key: String, _ way: [Any], _ at: [NSNumber]) {   // from small to large
                let m = CAKeyframeAnimation(keyPath: key); m.values = on ? way : way.reversed(); m.keyTimes = on ? at : at.reversed().map { NSNumber(value: 1 - $0.doubleValue) }
                m.fillMode = .both; m.isRemovedOnCompletion = on; l.add(m, forKey: "grow." + key)
            }
            mask.path = on ? all : row; layer.mask = mask
            go(mask, "path", [row, cut, all], [0, 0.9, 1]); go(layer, "transform", [NSValue(caTransform3D: small), NSValue(caTransform3D: CATransform3DIdentity)], [0, 1])
            go(layer, "opacity", [0, 1, 1], [0, 0.12, 1])
            CATransaction.commit()
        }
    }
}

/// One colour behind everything: the playing album's, deep in dark mode and pale in light mode, whatever its cover, so that text always reads the same.
/// It fades over when another album plays. ETA's purple while there is no cover, grey for a cover without colour.
struct Wash: View {
    let url: URL?
    static let eta = 0.72
    static func colour(_ hue: Double?, dark: Bool) -> Color { Color(hue: hue ?? 0, saturation: hue == nil ? 0 : dark ? 0.75 : 0.34, brightness: dark ? 0.31 : 0.92) }
    static func hue(of url: URL?) async -> Double? { if let url, await Cover.of(url) != nil { await Cover.hue(url) } else { eta } }
    private static var last: Double? = eta   // a new one starts with the colour that shows
    @State private var hue: Double? = Wash.last
    @State private var turn = 0   // as in CoverView
    @Environment(\.accessibilityReduceTransparency) private var plain
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Group {
            if plain { Color(white: dark ? 0.09 : 0.9) } else { Self.colour(hue, dark: dark) }
        }
        .ignoresSafeArea().accessibilityHidden(true)
        .onReceive(NotificationCenter.default.publisher(for: Cover.changed)) { _ in turn += 1 }
        .task(id: "\(turn) \(url?.path ?? "")") {
            let found = await Self.hue(of: url)
            Self.last = found
            if found != hue { withAnimation(still ? nil : .easeInOut(duration: 1)) { hue = found } }
        }
    }
}

/// The same for a window of its own, such as Tidy Up Library: always the colour the player has.
struct Ground: View {
    @ObservedObject var p: Player
    @AppStorage("albumArt") private var art = true
    var body: some View { Wash(url: art ? p.shown?.url : nil) }
}

/// The player, floating over the songs: its buttons, what plays, and where it is.
struct NowPlaying: View {
    @ObservedObject var p: Player
    let track: Track?, selected: Int?
    var show: (() -> Void)?   // the way to its album
    @State private var scrub: Double?
    @AppStorage("albumArt") private var art = true
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let pl = p.player
        let pos = pl?["position_s"] as? Double ?? (pl == nil ? track.map { p.startsAt($0) } : nil) ?? 0, dur = pl?["duration_s"] as? Double ?? (pl == nil ? track?.seconds : nil) ?? 0
        HStack(spacing: 18) {
            HStack(spacing: 18) {
                Button { p.run("play prev") } label: { Label("Previous", systemImage: "backward.fill") }.help("Previous")
                Button { p.playPause(selected: selected) } label: {
                    (pl != nil && !p.paused ? Label("Pause", systemImage: "pause.fill") : Label("Play", systemImage: "play.fill")).font(.system(size: 24)).frame(width: 26)
                }.keyboardShortcut(.space, modifiers: []).help("Play or pause")
                Button { p.run("play next") } label: { Label("Next", systemImage: "forward.fill") }.help("Next")
                if p.busy {   // last, and the bar grows: the other buttons stay where they are
                    Button { p.stop() } label: { Label("Stop", systemImage: "stop.fill") }.help(p.here.map { "Stop and release \($0.name)" } ?? "Stop").transition(.scale.combined(with: .opacity))
                }
            }.font(.system(size: 18)).labelStyle(.iconOnly).buttonStyle(.plain)
            if art { CoverView(url: track?.url, side: 40) }
            VStack(spacing: 1) {
                HStack(spacing: 12) {
                    if let show { Button(action: show) { names.contentShape(Rectangle()) }.buttonStyle(.plain).help(pl == nil ? "Show its album" : "Show the album that plays") } else { names }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(track?.station != nil ? "Live" : "\(mmss(scrub ?? pos)) / \(mmss(dur))").monospacedDigit()
                        if p.pausing { Text("Pausing…") } else if let q = p.quality { Text(q) } else if !p.busy, track != nil { Text(p.away ? "Disk not connected" : "Stopped") }
                    }.font(.caption).foregroundStyle(.secondary)
                }.lineLimit(1)
                Line(at: scrub ?? pos, of: dur) { s, done in
                    scrub = s
                    if done {
                        p.run("play seek \(s)")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { if scrub == s { scrub = nil } }   // until the new position arrives
                    }
                }.disabled(pl == nil || dur <= 0)
            }
            RingsButton(r: p.rings)
        }
        .padding(.leading, 26).padding(.trailing, 30).frame(height: 66).frame(maxWidth: p.busy ? 894 : 860).modifier(Floating())
        .frame(maxWidth: 894, alignment: .leading).animation(still ? nil : .snappy(duration: 0.25), value: p.busy)   // it grows to the right by the Stop button
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(track?.title ?? p.player?["track"] as? String ?? "Not Playing").fontWeight(.semibold)
            Text([track?.artist, track?.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " — ")).font(.callout)
        }
    }
}

/// Where the song is: a thin line, thicker under the pointer. Click or drag to move in the song.
struct Line: View {
    let at: Double, of: Double, move: (Double, Bool) -> Void
    @State private var over = false

    init(at: Double, of: Double, move: @escaping (Double, Bool) -> Void) { (self.at, self.of, self.move) = (at, of, move) }

    var body: some View {
        GeometryReader { g in
            let to = { (x: CGFloat) in min(max(x / max(g.size.width, 1), 0), 1) * of }
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.2))
                Capsule().fill(.primary.opacity(0.75)).frame(width: of > 0 ? g.size.width * min(max(at / of, 0), 1) : 0)
            }
            .frame(height: over ? 6 : 3).frame(maxHeight: .infinity).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { move(to($0.location.x), false) }.onEnded { move(to($0.location.x), true) })
        }
        .frame(height: 14).onHover { over = $0 }
        .accessibilityElement().accessibilityLabel("Position").accessibilityValue("\(mmss(at)) of \(mmss(of))")
        .accessibilityAdjustableAction { move(min(max(at + ($0 == .increment ? 10 : -10), 0), of), true) }
    }
}

/// A click on the empty part of the window's bar. Dragging the window, a double-click and the click that brings it to the front stay what they are.
struct BarClick: NSViewRepresentable {
    let click: () -> Void
    func makeNSView(context: Context) -> Spot { Spot() }
    func updateNSView(_ v: Spot, context: Context) { v.click = click }

    final class Spot: NSView {
        var click: () -> Void = {}
        private var monitor: Any?, waiting: DispatchWorkItem?

        override func viewDidMoveToWindow() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] e in self?.down(e); return e }
        }

        private func down(_ e: NSEvent) {
            waiting?.cancel()
            guard let w = window, e.window == w, w.isKeyWindow, e.clickCount == 1, e.locationInWindow.y > w.contentLayoutRect.maxY, let hit = w.contentView?.superview?.hitTest(e.locationInWindow),
                  hit === w.contentView || ["NSTitlebarView", "NSToolbarView"].contains(hit.className) else { return }   // not a button, nor a song that is scrolled up there
            let from = w.frame, job = DispatchWorkItem { [weak self] in if NSEvent.pressedMouseButtons & 1 == 0, w.frame == from { self?.click() } }
            waiting = job
            DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: job)
        }
    }
}
