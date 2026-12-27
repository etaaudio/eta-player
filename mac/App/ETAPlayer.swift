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

    static let extensions: Set<String> = ["flac", "m4a", "alac", "wav", "wave", "aif", "aiff", "aifc", "caf", "dsf", "dff", "mp3", "aac"]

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

// MARK: - Model

@MainActor final class Player: ObservableObject {
    @Published var tracks: [Track] = []
    @Published var status: [String: Any] = [:]
    @Published var peers: [String: Any] = [:]
    @Published var interfaces: [String: Any] = [:]
    @Published var message: String?
    @Published var loading = 0
    private var unread: [String] = []   // the saved playlist's files that are not in tracks yet
    private var restoring: Task<Void, Never>?
    private var queueRows: [Int] = []   // etad's queue index -> row in tracks
    private var timer: Timer?
    private var ticks = 0
    var watched = false   // by a phone (Remote.swift)
    private var asked = 0, starting = false   // songs asked for so far; the last one is on its way to etad
    var send = Etad.play   // the test has its own
    @Published private(set) var here = Here.shared.device   // the music goes to this Mac's own output; nil: a receiver
    @Published private(set) var hereVolume = -1.0   // that output's own, 0 to 1; -1: it has none
    private var troubleAt = 0
    private var moving: Task<Void, Never>?   // to another output: a song waits for it

    init() {
        unread = UserDefaults.standard.stringArray(forKey: "playlist") ?? []
        restore()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
    }

    var player: [String: Any]? { status["player"] as? [String: Any] }
    var paused: Bool { ["paused", "pausing"].contains(player?["state"] as? String) }
    var pausing: Bool { player?["state"] as? String == "pausing" }   // the receiver doesn't answer, and plays the songs it has stored
    var currentRow: Int? {
        guard let pl = player else { return nil }
        if let i = pl["index"] as? Int, i >= 1, i <= queueRows.count { return tracks.indices.contains(queueRows[i - 1]) ? queueRows[i - 1] : nil }
        return tracks.firstIndex { $0.url.lastPathComponent == pl["track"] as? String }   // etad played on while ETA Player was closed: by the file's name
    }

    /// The song that plays and up to nine after it, as etad has them. For the widget (WidgetFeed.swift).
    var coming: [Track] {
        guard let r = currentRow else { return [] }
        let after = queueRows.firstIndex(of: r).map { queueRows[($0 + 1)...].prefix(9) } ?? []
        return ([r] + after).filter(tracks.indices.contains).map { tracks[$0] }
    }

    /// "Bit-perfect · 16-bit / 44.1 kHz", or "Not bit-perfect · AAC 44.1": lossy and float files are made into 24-bit PCM. Only the format for a Mac's own speakers (`plain`) and what is converted or turned down. A DSD track: its own rate and how it travels, not the DoP carrier's 24-bit PCM rate.
    var quality: String? {
        guard let pl = player, let f = pl["format"] as? String, let r = pl["rate"] as? Int else { return nil }
        if let to = pl["to_rate"] as? Int, to > 0 {
            let loud = pl["loud"] as? Int ?? 100, cross = pl["crossfeed"] as? Bool == true, dsd = pl["to_dsd"] as? Int ?? 0
            let made = (loud < 100 ? "Volume \(loud) % · " : "") + (cross ? "Crossfeed · " : "")
            if dsd > 0 { return made + "Converted to DSD\(dsd) · DoP" }
            return made + "\(to == r && (loud < 100 || cross) ? "Dithered" : "Converted") to \(pl["to_bits"] as? Int ?? 0)-bit / \(String(format: "%g", Double(to) / 1000)) kHz"
        }
        let plain = pl["plain"] as? Bool == true, bits = "\(f.prefix { $0.isNumber })-bit / \(String(format: "%g", Double(r) / 1000)) kHz"
        if plain { return currentRow.map { tracks[$0].format } ?? bits }
        if pl["bit_perfect"] as? Bool == false { return "Not bit-perfect · " + (currentRow.map { tracks[$0].format } ?? "\(String(format: "%g", Double(r) / 1000)) kHz") }
        let dsd = pl["dsd_rate"] as? Int ?? 0, dop = pl["dop"] as? Bool ?? false
        return dsd > 0 ? "Bit-perfect · \(dsdName(dsd)) · \(dop ? "DoP" : "native DSD")"
                       : "Bit-perfect · " + bits
    }

    func poll() {
        // Each status redraws the whole window, track table included: once a second (the clock shows
        // seconds), and not at all while nothing is loaded and no window of ours can be seen.
        guard watched || player != nil || NSApp.windows.contains(where: { $0.isVisible && $0.occlusionState.contains(.visible) }) else { return }
        ticks += 1
        let slow = ticks % 2 == 1   // pairing and network lists: every 2 s
        Task.detached {
            var s = Etad.ask("status")
            let out = Here.shared.device, h = out == nil ? nil : Here.shared.state()
            if let h { s["player"] = h.player }   // nil takes away etad's own
            let p = slow ? Etad.ask("peers") : nil, i = slow ? Etad.ask("interfaces") : nil
            await MainActor.run { [s] in
                guard self.here == out else { return }   // another output was chosen meanwhile
                if let h {
                    if h.volume != self.hereVolume { self.hereVolume = h.volume }
                    if h.at != self.troubleAt { self.troubleAt = h.at; if !h.trouble.isEmpty { self.message = h.trouble } }
                }
                // redraw only on a change: an idle status is the same poll after poll
                let was = self.player
                if !(s as NSDictionary).isEqual(to: self.status) { self.status = s }
                if !s.isEmpty { self.goOn(after: was) }
                if let p, !(p as NSDictionary).isEqual(to: self.peers) { self.peers = p }
                if let i, !(i as NSDictionary).isEqual(to: self.interfaces) { self.interfaces = i }
            }
        }
    }

    /// etad gets its queue when a song is started. When it ends, whatever stands below it in the playlist comes next: songs added meanwhile, or a list longer than etad takes.
    private func goOn(after was: [String: Any]?) {
        guard player == nil, let was, was["state"] as? String == "playing", let i = was["index"] as? Int, i > 0, i == queueRows.count, let last = queueRows.last,
              let at = was["position_s"] as? Double, let long = was["duration_s"] as? Double, long > 0, at > long - 3,   // not when it was stopped
              let next = tracks.indices.first(where: { $0 > last && tracks[$0].playable }) else { return }
        play(row: next)
    }

    /// A socket command; shows the error if it fails.
    func run(_ cmd: String) {
        Task.detached {
            let r = cmd.hasPrefix("play ") && Here.shared.device != nil ? Here.shared.ask(cmd) : Etad.ask(cmd)
            await MainActor.run {
                if r["ok"] as? Bool != true { self.message = "\(cmd): \(r["error"] as? String ?? "failed")" }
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
                await MainActor.run { if !Task.isCancelled { self.tracks += batch; self.unread.removeFirst(n) } }
                (new, done, shown) = ([], i + 1, Date())
            }
            await MainActor.run { if !Task.isCancelled { self.loading -= 1; self.restoring = nil } }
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

    func remove(_ ids: Set<Track.ID>) {
        if ids.isEmpty { return }
        tracks.removeAll { ids.contains($0.id) }
        queueRows = []   // the playing queue no longer maps to rows
        save()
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

    /// Play from this row. etad takes up to 200 tracks: a window around it.
    func play(row: Int, at: Double = 0) {
        guard tracks.indices.contains(row) else { return }
        let lo = max(0, row - 50)
        let rows = Array(lo..<min(tracks.count, lo + 200)).filter { tracks[$0].playable || $0 == row }
        guard tracks[row].playable else { message = "\(tracks[row].title): \(tracks[row].format)"; return }
        let urls = rows.map { tracks[$0].url }, start = rows.firstIndex(of: row) ?? 0
        queueRows = rows
        asked += 1; starting = true
        let mine = asked, send = send, here = here, moving = moving
        Task.detached {
            await moving?.value
            if here != nil {   // it opens them itself: it is this user's
                guard await MainActor.run(body: { self.asked == mine }) else { return }
                let e = Here.shared.play(urls, start: start)
                if e == nil, at > 0 { _ = Here.shared.ask("play seek \(at)") }
                return await MainActor.run { if self.asked == mine { self.starting = false }; if let e { self.message = e }; self.poll() }
            }
            let files = Etad.opened(urls)
            guard await MainActor.run(body: { self.asked == mine }) else { return files.forEach { if $0.fd >= 0 { close($0.fd) } } }   // another song was asked for meanwhile
            let e = send(files, start)
            if e == nil, at > 0 { _ = Etad.ask("play seek \(at)") }
            await MainActor.run { if self.asked == mine { self.starting = false }; if let e { self.message = e }; self.poll() }
        }
    }

    /// An album from the library: it joins the end of the playlist, unless it is in there already, and plays.
    func play(album: [URL], from: Int) {
        if let at = tracks.indices.first(where: { tracks[$0...].prefix(album.count).map(\.url.path) == album.map(\.path) }) { return play(row: at + from) }
        loading += 1
        Task.detached {
            let new = sideBySide(album, Track.init)
            await MainActor.run {
                self.loading -= 1
                self.tracks += new
                self.save()
                self.play(row: self.tracks.count - new.count + from)
            }
        }
    }

    /// The music stops first: the next output may be much louder.
    func playTo(_ d: Here.Device?) {
        let before = here
        here = d; hereVolume = -1; status["player"] = nil; asked += 1; starting = false
        let last = moving
        moving = Task.detached {
            await last?.value
            if before == nil { _ = Etad.ask("play stop") }
            Here.shared.choose(d)
            await MainActor.run { self.poll() }
        }
    }

    func playPause(selected: Int?) {
        if player != nil { run("play toggle") } else if !starting { play(row: selected ?? tracks.firstIndex { $0.playable } ?? 0) }
    }
}

// MARK: - Views

/// The app, or its second process, which has the sound of one of this Mac's outputs (Output.c).
@main enum Start {
    @MainActor static func main() {
        let a = CommandLine.arguments
        if a.count == 3, a[1] == "--play-here" { exit(out_process(a[2])) }
        ETAPlayerApp.main()
    }
}

struct ETAPlayerApp: App {
    @StateObject private var parts = SystemParts()   // Install.swift: the driver and etad this app carries

    @StateObject private var update = PlayerUpdate()   // CheckUpdate.swift

    var body: some Scene {
        WindowGroup("ETA Player") { ContentView(parts: parts) }.defaultSize(width: 1240, height: 760)
            .windowToolbarStyle(.unified(showsTitle: false))
            .commands {
                BarMenus()
                CommandGroup(after: .appInfo) {
                    Button("Check for Updates…") { update.check() }.disabled(update.busy || parts.busy)
                    Button("Uninstall ETA…") { parts.uninstall() }.disabled(parts.busy)
                }
            }
    }
}

/// What the bar's items do, for the menu bar: a bar can't be the only place that has a command.
struct BarActions: Equatable {
    let playing, inAlbum, receiver: Bool, folders: [String]   // what the menus show
    let library: MusicLibrary, tidy: TidyItem
    let back, find, addMusic, stop, showReceiver, phone, update: @MainActor () -> Void, remove: @MainActor (String) -> Void

    /// Without the closures, which act on the window as it is then: the menus aren't made anew with each second of a song.
    static func == (a: Self, b: Self) -> Bool { (a.playing, a.inAlbum, a.receiver, a.folders) == (b.playing, b.inAlbum, b.receiver, b.folders) && a.library === b.library }
}

extension FocusedValues {
    private struct BarKey: FocusedValueKey { typealias Value = BarActions }
    var bar: BarActions? { get { self[BarKey.self] } set { self[BarKey.self] = newValue } }
}

/// The library's orders by name, for the bar and the View menu.
struct SortPicker: View {
    @AppStorage("libraryOrder") private var order = Order.tempo
    var body: some View { Picker("Sort By", selection: $order) { ForEach(Order.allCases) { Text($0.rawValue).tag($0) } } }
}

struct BarMenus: Commands {
    @FocusedValue(\.bar) private var bar
    @AppStorage("albumArt") private var art = true
    @AppStorage("showsLibrary") private var browsing = false

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Add Music…") { bar?.addMusic() }.keyboardShortcut("o").disabled(bar == nil)
            Menu("Music Folders") {
                if let bar {
                    Button("Add Folder…") { LibraryFolders(library: bar.library).choose() }
                    Button("Look for Changed Files") { bar.library.scan(everyFile: true) }.disabled(bar.folders.isEmpty)
                    Button("Read Everything Again") { bar.library.scan(again: true) }.disabled(bar.folders.isEmpty)
                    if !bar.folders.isEmpty { Section("Remove from Library") { ForEach(bar.folders, id: \.self) { f in Button(f) { bar.library.remove(f); bar.remove(f) } } } }
                    bar.tidy
                }
            }.disabled(bar == nil)
        }
        CommandGroup(after: .textEditing) { Button("Search Your Music…") { bar?.find() }.keyboardShortcut("f").disabled(bar == nil) }
        CommandGroup(before: .toolbar) {   // the View menu
            Toggle("Playlist", isOn: Binding(get: { !browsing }, set: { _ in browsing = false })).keyboardShortcut("1")
            Toggle("Library", isOn: Binding(get: { browsing }, set: { _ in browsing = true })).keyboardShortcut("2")
            Button("Back to Library") { bar?.back() }.keyboardShortcut("[").disabled(bar?.inAlbum != true)
            SortPicker().disabled(!browsing || bar?.inAlbum == true)
            Divider()
            Button(bar?.receiver == true ? "Hide Receiver" : "Show Receiver") { bar?.showReceiver() }.disabled(bar == nil)
            Toggle("Show Album Art", isOn: $art)
            Button("Small Player") { SmallPlayer.shared.shown ? SmallPlayer.shared.back() : SmallPlayer.shared.show() }.keyboardShortcut("m", modifiers: [.command, .shift])
        }
        CommandMenu("Controls") { Button("Stop") { bar?.stop() }.keyboardShortcut(".").disabled(bar?.playing != true) }
        CommandGroup(after: .appInfo) {
            if Remote.used { Button("iPhone Remote…") { bar?.phone() }.disabled(bar == nil) }
            Button("Update Receiver from a File…") { bar?.update() }.disabled(bar == nil)
        }
    }
}

struct ContentView: View {
    @ObservedObject var parts: SystemParts
    @StateObject private var p = Player()
    @State private var sel = Set<Track.ID>()
    @State private var dropping = false
    @State private var updating = false     // the receiver's update window (UpdateReceiver.swift)
    @State private var updateFile: URL?
    @State private var finding = false      // the search bubble (eta-library)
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
    @StateObject private var library = MusicLibrary()

    var selectedRow: Int? { p.tracks.firstIndex { sel.contains($0.id) } }

    var body: some View {
        Group {
            beside
        }
        .frame(minWidth: 900, minHeight: 560)   // the bar with the receiver open; narrower, macOS puts its last buttons into a menu
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in parts.refresh() }
        .alert("ETA", isPresented: Binding(get: { p.message != nil }, set: { if !$0 { p.message = nil } })) {
            Button("OK") { p.message = nil }
        } message: { Text(p.message ?? "") }
        .onChange(of: p.player == nil || p.paused ? nil : Set(p.tracks.map(\.url.path)), initial: true) { library.playing = $1 }   // the covers of other albums are looked at later
        .onAppear { Remote.shared.p = p; Remote.shared.shelf.library = library; MediaKeys.shared.p = p; SmallPlayer.shared.p = p; WidgetFeed.shared.p = p }
        .sheet(isPresented: $updating) { UpdateReceiver(p: p, file: $updateFile) }
    }

    /// The playing album and the songs on its colour, the player and the receiver floating over them.
    var beside: some View {
        VStack(spacing: 0) {
            if parts.state != .ok { InstallBanner(parts: parts) }
            Group { if browsing { covers } else { playlist } }
                .scrollIndicators(folded ? .automatic : .never)   // one scroll bar at a time: the receiver's own
                .overlay(alignment: .topTrailing) { if !folded { receiver } }
        }
        .overlay(alignment: .topTrailing) {   // what they stand for, below the bar
            if over, !panel, p.here == nil { EtaPanel(p: p, tag: true).padding(.top, 6).padding(.trailing, 8).allowsHitTesting(false).transition(.opacity) }
        }
        .overlay { if !folded { CrossfeedOver(receiver: CGPoint(x: 390, y: parts.state == .ok ? -44 : 8)) } }
        .animation(.easeOut(duration: 0.15), value: over)
        .navigationTitle(title)   // not in the bar, which says it already: for the Window menu and Mission Control
        .focusedSceneValue(\.bar, actions)
        .background { Wash(url: art ? current?.url : nil) }
        .background { BarClick { if folded, browsing || !p.tracks.isEmpty { toCovers() } } }
        .toolbar { bar }
        .toolbarBackground(.hidden, for: .windowToolbar)
    }

    /// The library, above the player. The receiver floats over it, as over the songs: opening it moves nothing.
    var covers: some View {
        LibraryView(library: library, play: { p.play(album: $0, from: $1) }, drop: drop, removed: { p.remove(folder: $0) }, field: false, search: finding ? nil : { finding = true })
            .safeAreaInset(edge: .bottom) { NowPlaying(p: p, track: current, selected: nil).padding(.horizontal, 28).padding(.bottom, 16) }
    }

    /// The receiver: glass over the songs' right end, as tall as what it shows, so that nothing behind it moves. It ends above the player.
    var receiver: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Grow(open: panel, still: still, away: { if !Crossfeed.shared.open { show(false) } }, done: { folded = !panel }) {
            VStack(spacing: 0) {
                if p.here == nil {
                    EtaPanel(p: p, pairedRow: { AnyView(CheckUpdate(p: p, name: $0, caption: $1, toggle: $2)) }, sidebar: true).scrollContentBackground(.hidden).modifier(Bar(width: $scrollBar))
                } else { HereCard(p: p).onAppear { scrollBar = 0 } }
                PlayTo(p: p)
            }
                .background { if !browsing { Wash(url: art ? current?.url : nil).opacity(0.7) } }   // the album's colour, and the text on it stays readable; the library has its own, which shows through
                .background(.regularMaterial).clipShape(shape)
                .overlay { shape.strokeBorder(.white.opacity(0.18)).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.3), radius: 14, y: 4)
        }
        .frame(width: 350 + 40).padding(.top, parts.state == .ok ? -44 : 8).padding(.bottom, 92)   // 20 on each side for the shadow; up to the window's top
    }

    /// The bar goes along: its other buttons glide as the receiver grows and shrinks.
    func show(_ on: Bool) {
        panel = on; if on { folded = false }
        withAnimation(still ? nil : .timingCurve(0.4, 0, 0.2, 1, duration: growTime)) { room = on ? 1 : 0 }
    }

    var current: Track? { p.currentRow.flatMap { p.tracks.indices.contains($0) ? p.tracks[$0] : nil } }

    var inAlbum: Bool { browsing && library.inAlbum }
    var title: String { !browsing ? "Playlist" : library.albums.first { $0.id == library.opened }?.title ?? "Library" }
    var tidy: TidyItem { TidyItem(folders: library.folders) { library.scan() } }

    var actions: BarActions {
        BarActions(playing: p.player != nil, inAlbum: inAlbum, receiver: panel, folders: library.folders, library: library, tidy: tidy,
                   back: toCovers, find: { finding.toggle() }, addMusic: addWithPanel, stop: { p.run("play stop") }, showReceiver: { show(!panel) },
                   phone: { phone = true }, update: { updateFile = nil; updating = true }, remove: { p.remove(folder: $0) })
    }

    /// Three groups: where you are, what you can do there, and the way to the DAC. Each command is in BarMenus too.
    @ToolbarContentBuilder var bar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {   // always there, so that the switch beside it stays in its place
            Button { toCovers() } label: { Label("Back", systemImage: "chevron.backward") }.help("Back to the library (⌘[)").disabled(!inAlbum)
        }
        ToolbarItem(placement: .navigation) {
            Picker("Show", selection: $browsing) { Text("Playlist").tag(false); Text("Library").tag(true) }.pickerStyle(.segmented).labelsHidden()
        }
        ToolbarItem(placement: .principal) { Spacer() }   // the buttons to the right
        ToolbarItem(placement: .primaryAction) {   // by itself: in the group, the wheel that comes and goes would close the bubble
            Button { finding.toggle() } label: { Label("Search", systemImage: "magnifyingglass") }.help("Search your music (⌘F)").popover(isPresented: $finding, arrowEdge: .bottom) {
                let there = Set(p.tracks.map(\.url.path))
                SearchBubble(library: library, has: { there.contains($0.path) }, add: { p.add(urls: $0) }) { finding = false; library.show($0.id); browsing = true }
            }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if p.loading > 0, !browsing || library.doing == nil { ProgressView().controlSize(.small).padding(.leading, 10) }   // clear of the glass's round end; LibraryFolders has its own, and one is enough
            if browsing {
                Menu { SortPicker().pickerStyle(.inline).labelsHidden() } label: { Label("Sort By", systemImage: "arrow.up.arrow.down") }.menuIndicator(.hidden).help("Sort the library").disabled(inAlbum)
                LibraryFolders(library: library, more: AnyView(tidy)) { p.remove(folder: $0) }.menuIndicator(.hidden)
            } else { Button { addWithPanel() } label: { Label("Add Music", systemImage: "plus") }.help("Add files or folders") }
            Menu {
                if Remote.used { Button("iPhone Remote…") { phone = true } }
                Button("Update Receiver from a File…") { updateFile = nil; updating = true }
                Button("Stop") { p.run("play stop") }.disabled(p.player == nil)
                Toggle("Show Album Art", isOn: $art)
                Button("Small Player") { SmallPlayer.shared.show() }
            } label: { Label("More", systemImage: "ellipsis") }.menuIndicator(.hidden).popover(isPresented: $phone) { RemoteView(r: .shared) }
        }
        if #available(macOS 26, *) {
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) { way }.sharedBackgroundVisibility(folded ? .automatic : .hidden)
        } else { ToolbarItem(placement: .primaryAction) { way } }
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

    /// The album at the top: the one that plays, else the first in the list.
    var top: Track? { current ?? p.tracks.first }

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
    func toCovers() { withAnimation(browsing && !still ? .easeOut(duration: 0.2) : nil) { library.opened = nil }; browsing = true }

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
        .safeAreaInset(edge: .bottom) { NowPlaying(p: p, track: current, selected: selectedRow).padding(.horizontal, 28).padding(.bottom, 16) }
        .contextMenu(forSelectionType: Track.ID.self) { actions($0) } primaryAction: { play($0) }   // double-click
        .onDeleteCommand { p.remove(sel) }
        .dropDestination(for: URL.self) { u, _ in drop(u); return true } isTargeted: { dropping = $0 }
        .overlay {
            if p.tracks.isEmpty && p.loading > 0 { ProgressView("Loading playlist…") } else if p.tracks.isEmpty {
                ContentUnavailableView("Drop music here", systemImage: "music.note.list",
                                       description: Text("Add songs or whole folders.\nETA Player plays FLAC, ALAC, WAV, AIFF, CAF, MP3 and AAC. DSF and DFF are in beta."))
            }
        }
        .overlay { if dropping { RoundedRectangle(cornerRadius: 8).stroke(.tint, lineWidth: 3).padding(4) } }
    }

    /// Files join the playlist. Folders join the library: one album shows there, several are a playlist too.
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
            guard !new.isEmpty else { p.message = "ETA Player found no music it can play in this folder."; return }
            library.add(dirs)
            if albums.count == 1, files.isEmpty { library.show(albums.first!); browsing = true } else { p.tracks += new; p.save(); browsing = false }
        }
    }

    func addWithPanel() {
        let o = NSOpenPanel()
        o.allowsMultipleSelection = true
        o.canChooseDirectories = true
        if o.runModal() == .OK { p.add(urls: o.urls) }
    }
}

/// ETA's driver and service: install them (first launch), update them (a newer ETA Player), or move
/// the app to Applications first (opened from the DMG).
struct InstallBanner: View {
    @ObservedObject var parts: SystemParts

    var body: some View {
        let (title, text): (String, String) = switch parts.state {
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
                if let e = parts.error { Text(e).font(.caption).foregroundStyle(.red) }
            }
            Spacer()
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

    var body: some View {
        ZStack {
            if let image { Image(nsImage: image).resizable().scaledToFill() } else {
                Rectangle().fill(.quaternary)
                Image(systemName: "music.note").font(.system(size: side * 0.42)).foregroundStyle(.secondary)
            }
        }
        .frame(width: side, height: side).clipped()   // square corners: album art is square
        .accessibilityHidden(true)
        .task(id: url) { if let url { image = side > 80 ? await Cover.large(url) : await Cover.of(url) } else { image = nil } }
    }
}

/// The player's glass: clear, with light on its edge. Solid where there is no glass.
struct Floating: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var plain

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        Group {
            if #available(macOS 26, *), !plain {
                content.background(.white.opacity(dark ? 0.04 : 0.18), in: Capsule()).glassEffect(.regular.interactive(), in: .capsule)
            } else {
                content.background(dark ? Color(white: 0.2) : .white, in: Capsule())
            }
        }
        .overlay { Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(dark ? 0.3 : 0.9), .white.opacity(dark ? 0.08 : 0.4)], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false) }
        .shadow(color: .black.opacity(dark ? 0.4 : 0.2), radius: 16, y: 6)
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
        content.opacity(room * 2 - 1).frame(width: 140 + (364 - 140) * room, alignment: .trailing)
            .overlay(alignment: .trailing) { icons.opacity(0.87).fixedSize().modifier(Pill()).padding(.trailing, 4).opacity(1.2 - room * 6).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

/// Glass like that of the bar around its buttons, for icons that aren't there yet.
struct Pill: ViewModifier {
    func body(content: Content) -> some View { if #available(macOS 26, *) { content.frame(height: 36).glassEffect(.regular, in: .capsule) } else { content } }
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
    private static let eta = 0.72
    private static var last: Double? = eta   // a new one starts with the colour that shows
    @State private var hue: Double? = Wash.last
    @Environment(\.accessibilityReduceTransparency) private var plain
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        Group {
            if plain { Color(white: dark ? 0.09 : 0.9) } else { Color(hue: hue ?? 0, saturation: hue == nil ? 0 : dark ? 0.75 : 0.34, brightness: dark ? 0.31 : 0.92) }
        }
        .ignoresSafeArea().accessibilityHidden(true)
        .task(id: url) {
            var found: Double? = Self.eta
            if let url, await Cover.of(url) != nil { found = await Cover.hue(url) }
            Self.last = found
            if found != hue { withAnimation(still ? nil : .easeInOut(duration: 1)) { hue = found } }
        }
    }
}

/// The player, floating over the songs: its buttons, what plays, and where it is.
struct NowPlaying: View {
    @ObservedObject var p: Player
    let track: Track?, selected: Int?
    @State private var scrub: Double?
    @AppStorage("albumArt") private var art = true

    var body: some View {
        let pl = p.player
        let pos = pl?["position_s"] as? Double ?? 0, dur = pl?["duration_s"] as? Double ?? 0
        HStack(spacing: 18) {
            HStack(spacing: 18) {
                Button { p.run("play prev") } label: { Label("Previous", systemImage: "backward.fill") }.help("Previous")
                Button { p.playPause(selected: selected) } label: {
                    (pl != nil && !p.paused ? Label("Pause", systemImage: "pause.fill") : Label("Play", systemImage: "play.fill")).font(.system(size: 24)).frame(width: 26)
                }.keyboardShortcut(.space, modifiers: []).help("Play or pause")
                Button { p.run("play next") } label: { Label("Next", systemImage: "forward.fill") }.help("Next")
            }.font(.system(size: 18)).labelStyle(.iconOnly).buttonStyle(.plain)
            if art { Button { SmallPlayer.shared.show() } label: { CoverView(url: track?.url, side: 40) }.buttonStyle(.plain).help("Small player").accessibilityLabel("Small Player") }
            VStack(spacing: 1) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(track?.title ?? pl?["track"] as? String ?? "Not Playing").fontWeight(.semibold)
                        Text([track?.artist, track?.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " — ")).font(.callout)
                    }
                    Spacer(minLength: 0)
                    VStack(alignment: .trailing, spacing: 0) {
                        Text("\(mmss(scrub ?? pos)) / \(mmss(dur))").monospacedDigit()
                        if p.pausing { Text("Pausing…") } else if let q = p.quality { Text(q) }
                    }.font(.caption).foregroundStyle(.secondary)
                }.lineLimit(1)
                Line(at: scrub ?? pos, of: dur) { s, done in
                    scrub = s
                    if done {
                        p.run("play seek \(s)")
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { scrub = nil }   // until the new position arrives
                    }
                }.disabled(pl == nil || dur <= 0)
            }
        }
        .padding(.leading, 26).padding(.trailing, 30).frame(height: 66).frame(maxWidth: 860).modifier(Floating())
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
