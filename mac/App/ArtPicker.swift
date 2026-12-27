// Album Art, on the screen of Tidy Up Library: shows the cover of every album, and lets the user pick another one. It has an ETA Meta of its own, which runs while
// this shows. Only the button Search Online asks the internet, and only Use This Cover writes. SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - What it does

@MainActor final class ArtPicker: ObservableObject {
    enum State { case off, reading, ready, ended }
    struct Entry: Identifiable {
        let id: Int                 // the engine's number
        var has: Bool
        let shared: Bool, artist, title, folder: String
        let find: String            // what the search looks through
        var doubt = ""              // why its cover may be wrong: only a hint
        var turn = 0                // one more with every new cover
        var known: Album?           // the same one in the library
        var key: String { folder + "\n" + title.lowercased() }   // as Album.ID
        var name: String { title.isEmpty ? (folder as NSString).lastPathComponent : title }
    }
    struct Choice: Identifiable {
        let id: Int                 // the engine's number; less than 0: the user's own file
        let kind, from, size: String
        var picture: NSImage?, file: URL?
    }
    private struct Order { let what: String, album: Int, visit: Int, choice: Int }
    private struct Saved { let album: Int, had: Bool, doubt: String }

    @Published private(set) var state = State.off
    @Published private(set) var count = ""
    @Published private(set) var note = "" { didSet { if !note.isEmpty { AccessibilityNotification.Announcement(note).post() } } }
    @Published private(set) var bad = false             // the note is about something that didn't work
    @Published private(set) var albums: [Entry] = []    // those that may have a wrong cover first, then those without one
    @Published private(set) var open: Int?              // the album on screen: where in albums
    @Published private(set) var choices: [Choice] = []
    @Published private(set) var present: Int?           // the choice that is the cover now
    @Published var picked: Int?
    @Published private var orders: [Order] = []         // those without an end yet; the first one is at work
    @Published private var saved: [Saved] = []          // the last one is undone first
    @Published private(set) var cut = false            // a change of before was cut off: Undo is offered
    var changed: ([String]) -> Void = { _ in }         // songs in these folders were written to
    var library: () -> [Album] = { [] }

    private let exe: URL
    private var eng: MetaEngine?
    private var folder = "", coming: [Entry] = [], visit = 0, own = 0, had = 0, why = "", undone = 0, checked = false

    init(_ exe: URL) { self.exe = exe }

    var album: Entry? { open.map { albums[$0] } }
    var looking: Bool { orders.contains { $0.what == "options" && $0.visit == visit } }
    var searching: Bool { orders.contains { $0.what == "options-online" && $0.visit == visit } }
    var checking: Bool { orders.contains { $0.what == "check-art" } }
    var saving: Bool { orders.contains { $0.what.hasPrefix("use") || $0.what == "undo" } }
    var shown: Choice? { choices.first { $0.id == picked } }
    var canUse: Bool { !saving && picked != nil && picked != present }
    /// The album whose cover Undo puts back: here only the open one.
    var undoes: Entry? { saved.last.flatMap { s in albums.first { $0.id == s.album } }.flatMap { a in open == nil || album?.id == a.id ? a : nil } }

    // MARK: buttons

    func start(_ folder: String) {
        close()
        self.folder = folder
        state = .reading; count = "Reading the folder"
        eng = MetaEngine(exe) { [weak self] f, body in self?.hear(f, body) }
        order("open", folder); order("arts")
        if orders.count < 2 { finish("ETA Meta didn't start.") }
    }
    func close() {
        eng?.end(); eng = nil
        visit += 1
        orders = []; saved = []; cut = false; checked = false; albums = []; coming = []; choices = []; open = nil; note = ""; state = .off
    }
    func show(_ id: Int) {
        guard state == .ready, !saving, let at = albums.firstIndex(where: { $0.id == id }) else { return }
        away()
        open = at
        order("options", String(id))
    }
    func leave() {
        guard !saving else { return }
        away()
        if state == .ready, !checked, !checking { order("check-art") }   // a click on an album had stopped it
    }
    private func away() {
        stop()
        visit += 1
        open = nil; choices = []; present = nil; picked = nil; say("")
    }
    func search(_ artist: String, _ title: String) {
        guard let album, !searching, !saving else { return }
        say(""); had = choices.count
        order("options-online", String(album.id), artist, title)
    }
    func stop() { if looking || searching || checking { _ = eng?.send("stop") } }
    func use() {
        guard canUse, let album, let c = shown else { return }
        stop()   // the search has shown enough
        say(""); why = ""
        if let f = c.file { order("use-file", String(album.id), f.path, choice: c.id) } else { order("use", String(album.id), String(c.id), choice: c.id) }
    }
    func undo() {
        guard undoes != nil || cut && open == nil, !saving else { return }
        stop()
        say(""); undone = 0; why = ""
        order("undo", folder)
    }

    /// The user's own picture joins the others, and is picked. Nothing is written yet.
    func take(_ file: URL) {
        guard open != nil, !saving else { return }
        let here = visit
        Task {
            let (choice, wrong) = await Task.detached { () -> (Choice?, String) in
                guard ((try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) <= 20_000_000 else { return (nil, "too-large") }
                guard let d = try? Data(contentsOf: file), let s = CGImageSourceCreateWithData(d as CFData, nil), let type = CGImageSourceGetType(s) as String?,
                      [UTType.jpeg.identifier, UTType.png.identifier].contains(type), let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
                      let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int else { return (nil, "no-picture") }
                guard w * h <= 50_000_000 else { return (nil, "too-large") }
                guard let i = Cover.small(s, 600) else { return (nil, "no-picture") }
                return (Choice(id: 0, kind: "own", from: file.path, size: Self.size(w, h), picture: i, file: file), "")
            }.value
            guard here == visit, !saving else { return }
            guard let c = choice else { say(Self.reason(wrong), bad: true); return }
            own -= 1; say("")
            choices.insert(Choice(id: own, kind: c.kind, from: c.from, size: c.size, picture: c.picture, file: c.file), at: present == choices.first?.id ? min(1, choices.count) : 0)
            picked = own
        }
    }

    /// The albums that fit, in their order.
    func fits(_ words: String, bare: Bool) -> [Entry] {
        let w = Self.plain(words).split(separator: " ")
        return albums.filter { a in (!bare || !a.has) && w.allSatisfy { a.find.contains($0) } }
    }

    // MARK: the engine

    private func order(_ what: String, _ rest: String..., choice: Int = 0) {
        let l = [what] + rest, sent: Bool?
        switch l.count { case 1: sent = eng?.send(l[0]); case 2: sent = eng?.send(l[0], l[1]); case 3: sent = eng?.send(l[0], l[1], l[2]); default: sent = eng?.send(l[0], l[1], l[2], l[3]) }
        if sent == true { orders.append(Order(what: what, album: open.map { albums[$0].id } ?? -1, visit: visit, choice: choice)) }
    }
    private func say(_ s: String, bad: Bool = false) { self.bad = bad; note = s }
    private func finish(_ s: String) { close(); state = .ended; say(s, bad: true) }

    private func hear(_ f: [String], _ body: Data?) {
        guard eng != nil else { return }
        guard let what = f.first else { finish("ETA Meta stopped. There was a problem."); return }
        func t(_ i: Int) -> String { i < f.count ? f[i] : "" }
        func n(_ i: Int) -> Int { Int(t(i)) ?? 0 }
        switch what {
        case "eta-meta": if t(1) != "1" { finish("Please update ETA: ETA Player and ETA Meta are from different versions.") }
        case "at": if t(1) == "songs" { count = "\(t(2)) of \(t(3)) songs read" }
        case "art": coming.append(Entry(id: n(1), has: t(2) != "none", shared: t(2) == "shared", artist: t(4), title: t(5), folder: t(6), find: Self.plain("\(t(4)) \(t(5)) \((t(6) as NSString).lastPathComponent)")))
        case "option":
            guard let o = orders.first, o.visit == visit, let body else { break }   // else it is for the album before
            let id = n(1)
            if t(2) == "now" { present = id }
            choices.append(Choice(id: id, kind: t(2), from: t(3), size: Self.size(n(4), n(5))))
            if picked == nil { picked = present }
            Task { [visit] in
                let i = await Task.detached { Cover.small(CGImageSourceCreateWithData(body as CFData, nil), 600) }.value
                if visit == self.visit, let at = choices.firstIndex(where: { $0.id == id }) { choices[at].picture = i }
            }
        case "unsaved": why = t(3)
        case "unfinished": cut = true
        case "doubt": if let at = albums.firstIndex(where: { $0.id == n(1) }) { albums[at].doubt = t(2) }
        case "unmoved": why = t(1)
        case "undone": undone = n(1)
        case "done", "failed": if !orders.isEmpty { ended(orders.removeFirst(), what == "done" ? "" : t(2)) }
        default: break
        }
    }

    /// No reason: it is done.
    private func ended(_ o: Order, _ failed: String) {
        let here = o.visit == visit
        switch o.what {
        case "open": if !failed.isEmpty { finish(Self.reason(failed)) }
        case "arts":
            if !failed.isEmpty { finish(failed == "unknown" ? "Please update ETA: this version of ETA Meta has no album art yet." : Self.reason(failed)); return }
            // After an undo: mostly the same albums with the same numbers, and the page stays.
            let same = Dictionary(coming.map { ($0.id, $0) }) { a, _ in a }
            if state == .ready, coming.count == albums.count, albums.allSatisfy({ same[$0.id]?.key == $0.key }) {
                for i in albums.indices { albums[i].has = same[albums[i].id]!.has }
                coming = []
                if open == nil, !checked { order("check-art") }
                break
            }
            if open != nil { visit += 1; open = nil; choices = [] }
            saved = []
            albums = coming.sorted { a, b in
                if a.has != b.has { return !a.has }
                let c = a.artist.localizedStandardCompare(b.artist)
                return (c == .orderedSame ? a.title.localizedStandardCompare(b.title) : c) == .orderedAscending
            }
            coming = []
            let known = Dictionary(library().map { ($0.id, $0) }) { a, _ in a }
            for i in albums.indices { albums[i].known = known[albums[i].key] }
            state = .ready
            order("check-art")   // from the disk alone
        case "check-art":   // an older ETA Meta doesn't know it: no marks then
            if failed == "stopped" { break }
            checked = true
            if open == nil { albums = albums.filter { !$0.doubt.isEmpty } + albums.filter { $0.doubt.isEmpty } }
        case "options", "options-online":
            guard here, !saving else { break }
            if o.what == "options-online", failed.isEmpty, choices.count == had {
                say(choices.reduce(0) { $0 + ($1.id < 0 ? 0 : 1) } < 24 ? "Nothing new was found online. Try another artist or title." : "You have 24 pictures, which is the limit. To start again, go back and click the album.")
            }
            else if failed == "stopped" { say("Stopped") }
            else if !failed.isEmpty { say(Self.reason(failed), bad: failed != "no-key") }
        case "use", "use-file":
            if !failed.isEmpty || !why.isEmpty { say(Self.reason(why.isEmpty ? failed : why), bad: true); break }
            guard let at = albums.firstIndex(where: { $0.id == o.album }) else { break }
            saved.append(Saved(album: o.album, had: albums[at].has && !(albums[at].shared && present == nil), doubt: albums[at].doubt))   // "shared" doesn't say whether it has one
            present = o.choice; albums[at].doubt = ""   // the user has looked
            new(at, true)
            say("Saved. This is the album's cover now.")
        case "undo":
            cut = false
            // The engine wants to open the folder again now, and numbers the pictures anew. Those from the internet are gone: nobody is asked again by itself.
            order("open", folder); order("arts")
            if let album { choices.removeAll { $0.id >= 0 }; present = nil; picked = nil; order("options", String(album.id)) }
            guard failed.isEmpty else { say(Self.reason(why.isEmpty ? failed : why), bad: true); break }
            if saved.isEmpty, undone > 0 { Cover.forget(); changed([folder]); say("Undone. Your songs are as they were before."); break }
            guard let s = saved.popLast(), undone > 0, let at = albums.firstIndex(where: { $0.id == s.album }) else { say("There was nothing to undo."); break }
            new(at, s.had); albums[at].doubt = s.doubt
            say(s.had ? "The old cover is back." : "The album has no cover again, as before.")
        default: break
        }
    }
    /// The disk has another cover for this album.
    private func new(_ at: Int, _ has: Bool) {
        ArtCell.kept.removeObject(forKey: albums[at].key as NSString)
        albums[at].has = has; albums[at].turn += 1
        Cover.forget(albums[at].known?.cover)
        changed([albums[at].folder])
    }

    static func reason(_ r: String) -> String {
        ["busy": "Some covers couldn't be looked up. MusicBrainz or Discogs is busy, or there is no internet. You can still use the ones here.",
         "no-key": "To search Discogs too, add your own key with the Discogs Key button on the Tidy Up screen.",
         "key-refused": "Discogs doesn't accept your key. You can still use the covers here.", "no-folder": "Can't find the folder.", "unread": "Some of the folder can't be read.",
         "no-picture": "That isn't a JPEG or PNG picture, or it is damaged.", "too-large": "That picture is too large. The limit is 20 MB and 50 million pixels.",
         "no-title": "First, type a title to search for.", "no-album": "That album isn't there any more.",
         "shared": "Other albums are in the same folder, and would get this cover too. Nothing was changed.",
         "not-saved": "The cover can't be saved. Is the disk full or write-protected? Nothing was changed.",
         "no-room": "The disk is full. Nothing was changed.",
         "not-moved": "The old cover couldn't be put back.",
         "not-shown": "That picture isn't there any more. Go back and click the album again."][r] ?? (r.contains(" ") ? "Nothing was changed. \(r)" : "It didn't work (\(r)).")   // some are sentences already
    }
    nonisolated private static func size(_ w: Int?, _ h: Int?) -> String { w ?? 0 > 0 && h ?? 0 > 0 ? "\(w!) × \(h!)" : "" }
    private static func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }
}

// MARK: - How it looks

struct ArtView<Folders: View>: View {
    @ObservedObject var a: ArtPicker
    let folder: String, folders: Folders, back: () -> Void
    @State private var words = ""
    @State private var bare = false
    @State private var artist = ""
    @State private var title = ""
    @State private var over = false // a picture is held above it
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            // It stays while an album is open, and so is where it was.
            all.opacity(a.open == nil ? 1 : 0).disabled(a.open != nil).accessibilityHidden(a.open != nil)
            if let album = a.album { page(album) }
        }
        .padding(20).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: a.open) { artist = a.album?.artist ?? ""; title = a.album?.title ?? "" }
    }

    @ViewBuilder private var says: some View {
        if !a.note.isEmpty { Text(a.note).font(.callout).foregroundStyle(a.bad ? AnyShapeStyle(TidyView.warning(scheme)) : AnyShapeStyle(.primary)).fixedSize(horizontal: false, vertical: true) }
    }

    // MARK: all albums

    private var all: some View {
        VStack(alignment: .leading, spacing: 14) {
            TidyTop(title: "Album Art", folders: folders, back: back)
            switch a.state {
            case .ready: grid
            case .reading: TidyMiddle { ProgressView().controlSize(.small); Text(a.count).foregroundStyle(.secondary).monospacedDigit() }
            case .ended: TidyMiddle { says; Button("Try Again") { a.start(folder) } }
            case .off: TidyMiddle { Text("Choose the folder with your music").foregroundStyle(.secondary) }
            }
        }
    }
    private var grid: some View {
        let some = a.fits(words, bare: bare), without = a.albums.reduce(0) { $0 + ($1.has ? 0 : 1) }
        return Group {
            HStack(spacing: 12) {
                Picker("Show", selection: $bare) { Text("All (\(a.albums.count))").tag(false); Text("No Cover (\(without))").tag(true) }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer(minLength: 0)
                TextField("Search", text: $words, prompt: Text("Artist or album")).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
            }
            if some.isEmpty { TidyMiddle { Text(a.albums.isEmpty ? "No music in this folder" : bare && words.isEmpty ? "Every album has a cover" : "No album fits").foregroundStyle(.secondary) } } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 128, maximum: 190), spacing: 16, alignment: .top)], spacing: 16) { ForEach(some) { b in ArtCell(album: b) { a.show(b.id) } } }
                        .padding(2).padding(.trailing, 6)   // clear of the scroll bar
                }
            }
            if let u = a.undoes, a.open == nil {
                HStack { if a.note.isEmpty { Text("“\(u.name)” has a new cover.").font(.callout).lineLimit(1) } else { says }; Spacer(); Button("Undo") { a.undo() }.disabled(a.saving) }
            } else if a.cut {
                HStack { Text("The last change didn't finish. Undo puts your songs back as they were.").font(.callout).foregroundStyle(TidyView.warning(scheme)).fixedSize(horizontal: false, vertical: true); Spacer(); Button("Undo") { a.undo() }.disabled(a.saving) }
            } else if !a.note.isEmpty { says } else {
                HStack(spacing: 6) {
                    if a.checking { ProgressView().controlSize(.small) }
                    Text(a.checking ? "Click an album to see its cover. Looking for covers that may be wrong…" : "Click an album to see its cover, and others to choose from.").font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: one album

    private func page(_ album: ArtPicker.Entry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Button { a.leave() } label: { Label("All Albums", systemImage: "chevron.left") }.keyboardShortcut(.cancelAction).disabled(a.saving)
                VStack(alignment: .leading, spacing: 0) {
                    Text(album.name).font(.title3.weight(.semibold)).lineLimit(1)
                    if !album.artist.isEmpty { Text(album.artist).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
                }
                Spacer(minLength: 0)
            }
            HStack(alignment: .top, spacing: 20) {
                large(album).frame(width: 220)
                VStack(alignment: .leading, spacing: 12) { pictures; Divider(); online }
            }
            HStack {
                Button("Choose File…") { choose() }.disabled(a.saving)
                Spacer()
                if a.undoes != nil { Button("Undo") { a.undo() }.disabled(a.saving) }
                Button("Use This Cover") { a.use() }.buttonStyle(.borderedProminent).disabled(!a.canUse)
            }
            .controlSize(.large)
        }
        .contentShape(Rectangle())
        .overlay { if over { RoundedRectangle(cornerRadius: 10).strokeBorder(Color.accentColor, lineWidth: 3).padding(-8).allowsHitTesting(false) } }
        .onDrop(of: [.fileURL, .jpeg, .png], isTargeted: $over, perform: dropped)
    }
    private func large(_ album: ArtPicker.Entry) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ArtPicture(picture: a.shown?.picture, sign: 48).frame(width: 220, height: 220).accessibilityHidden(true)
            Text(a.picked == nil ? a.looking ? "Looking on this Mac…" : "No cover" : a.picked == a.present ? "The cover now" : "Not used yet").font(.headline).padding(.top, 4)
            if let c = a.shown { Text(from(c)).font(.callout).foregroundStyle(.secondary).lineLimit(2).truncationMode(.middle).help(c.from) }
            if !album.doubt.isEmpty, a.picked == a.present {
                Text(["folder": "May be wrong: its folder has another front picture.", "copy": "May be wrong: a copy of this album has another cover."][album.doubt] ?? "May be wrong.").font(.callout).foregroundStyle(TidyView.warning(scheme)).fixedSize(horizontal: false, vertical: true)
            }
            if a.saving { HStack(spacing: 6) { ProgressView().controlSize(.small); Text("Saving…").font(.callout) } }
            says.padding(.top, 4)
            Spacer(minLength: 0)
        }
    }
    private var pictures: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 112, maximum: 150), spacing: 12, alignment: .top)], alignment: .leading, spacing: 14) { ForEach(a.choices) { tile($0) } }.padding(3).padding(.trailing, 6)
            if a.choices.isEmpty, !a.looking, !a.searching { Text("No picture on this Mac. Search online, choose a file, or drop a picture here.").foregroundStyle(.secondary).frame(maxWidth: 300).multilineTextAlignment(.center).padding(.top, 40).frame(maxWidth: .infinity) }
        }
        .frame(maxHeight: .infinity)
    }
    private func tile(_ c: ArtPicker.Choice) -> some View {
        let on = a.picked == c.id, now = a.present == c.id
        return Button { a.picked = c.id } label: {
            VStack(alignment: .leading, spacing: 2) {
                ArtPicture(picture: c.picture, sign: 28).aspectRatio(1, contentMode: .fit)
                    .overlay(alignment: .topLeading) { if now { Pip(text: "Now") } }
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor, lineWidth: 3).padding(-3).opacity(on ? 1 : 0) }
                Text(source(c)).font(.callout.weight(.medium)).lineLimit(1).padding(.top, 3)
                Text(from(c)).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Text(c.size).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(a.saving).help(c.from)
        .accessibilityLabel("\(source(c)), \(from(c)), \(c.size)\(now ? ", the cover now" : "")").accessibilityAddTraits(on ? .isSelected : [])
    }
    private var online: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("Artist", text: $artist).textFieldStyle(.roundedBorder).accessibilityLabel("Artist to search for")
                TextField("Album", text: $title).textFieldStyle(.roundedBorder).accessibilityLabel("Album to search for")
                if a.searching { ProgressView().controlSize(.small); Button("Stop") { a.stop() } }
                else { Button("Search Online") { a.search(artist, title) }.keyboardShortcut(.return).disabled(title.isEmpty || a.saving).help("⌘Return") }
            }
            Text("Sends this artist and album title to MusicBrainz, and to Discogs if you added a key. Never a file.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func source(_ c: ArtPicker.Choice) -> String {
        ["now": "Cover now", "disk": "On this Mac", "songs": "Inside the songs", "discogs": "Discogs", "musicbrainz": "MusicBrainz", "own": "Your file"][c.kind == "now" && a.present != c.id ? "" : c.kind] ?? "Cover before"
    }
    private func from(_ c: ArtPicker.Choice) -> String { c.from.hasPrefix("/") ? (c.from as NSString).lastPathComponent : c.from }

    private func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.jpeg, .png]; p.prompt = "Choose"
        if p.runModal() == .OK, let u = p.url { a.take(u) }
    }
    private func dropped(_ all: [NSItemProvider]) -> Bool {
        guard let p = all.first else { return false }
        if p.canLoadObject(ofClass: URL.self) { _ = p.loadObject(ofClass: URL.self) { u, _ in Task { @MainActor in if let u, u.isFileURL { a.take(u) } } }; return true }
        guard let type = [UTType.jpeg, .png].first(where: { p.hasItemConformingToTypeIdentifier($0.identifier) }) else { return false }   // from a browser: a picture without a file
        _ = p.loadDataRepresentation(for: type) { d, _ in
            let u = FileManager.default.temporaryDirectory.appendingPathComponent("Dropped \(UUID().uuidString.prefix(8)).\(type == .png ? "png" : "jpg")")
            if let d, (try? d.write(to: u)) != nil { Task { @MainActor in a.take(u) } }
        }
        return true
    }
}

/// The top of Album Art and of Release Dates.
struct TidyTop<Folders: View>: View {
    let title: String, folders: Folders, back: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            Button(action: back) { Label("Back", systemImage: "chevron.left") }
            Text(title).font(.title3.weight(.semibold))
            Spacer(minLength: 0)
            folders.frame(maxWidth: 180, alignment: .trailing).fixedSize()
        }
    }
}
/// What stands there instead of a list.
struct TidyMiddle<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { VStack(spacing: 10) { content }.multilineTextAlignment(.center).frame(maxWidth: 420).frame(maxWidth: .infinity, maxHeight: .infinity) }
}

/// All of a picture, whatever its shape.
private struct ArtPicture: View {
    let picture: NSImage?, sign: CGFloat
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6).fill(.quaternary)
            if let picture { Image(nsImage: picture).resizable().scaledToFit() } else { Image(systemName: "music.note").font(.system(size: sign)).foregroundStyle(.secondary) }
        }
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// Words on a picture.
private struct Pip: View {
    let text: String, sign: String?
    init(text: String, sign: String? = nil) { self.text = text; self.sign = sign }
    var body: some View {
        HStack(spacing: 3) { if let sign { Image(systemName: sign) }; Text(text) }
            .font(.caption.weight(.semibold)).lineLimit(1).padding(.horizontal, 7).padding(.vertical, 2).foregroundStyle(.white).background(.black.opacity(0.65), in: Capsule()).padding(6)
    }
}

/// An album among all: its cover is read when it comes into view.
struct ArtCell: View {
    let album: ArtPicker.Entry, press: () -> Void
    @State private var picture: NSImage?
    static let kept: NSCache<NSString, NSImage> = { let c = NSCache<NSString, NSImage>(); c.countLimit = 250; return c }()

    var body: some View {
        Button(action: press) {
            VStack(alignment: .leading, spacing: 2) {
                Color.clear.aspectRatio(1, contentMode: .fit)
                    .overlay { if let picture { Image(nsImage: picture).resizable().scaledToFill() } else { Rectangle().fill(.quaternary); Image(systemName: "music.note").font(.system(size: 36)).foregroundStyle(.secondary) } }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                    .overlay(alignment: .topLeading) { if !album.doubt.isEmpty { Pip(text: "May be wrong", sign: "questionmark.circle") } }
                Text(album.name).font(.callout.weight(.medium)).lineLimit(1).padding(.top, 3)
                Text(album.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("\(album.name), \(album.artist)\(album.has ? "" : ", no cover")\(album.doubt.isEmpty ? "" : ", may be wrong")")
        .task(id: album.turn) {
            if !album.has { picture = nil; return }
            let a = album, k = a.key as NSString
            if let i = Self.kept.object(forKey: k) { picture = i; return }
            // The library's small one at once, unless it is of the cover before; then a sharper one.
            if a.turn == 0, let c = a.known?.cover, let i = await Cover.of(c) { picture = i }
            guard (try? await Task.sleep(for: .seconds(0.1))) != nil else { return }   // not for those that rush by
            var u = a.known?.pictured
            if u == nil { u = await onThread { Self.song(a.folder, a.title, shared: a.shared) } }
            guard let u, let i = await Cover.large(u, 320) else { if a.turn > 0 { picture = nil }; return }
            if Task.isCancelled { return }
            Self.kept.setObject(i, forKey: k); picture = i
        }
    }

    /// A song of an album that isn't in the library, which Cover can ask for its picture.
    // ponytail: among many loose songs only the first 60 are looked at; the engine could name a song
    nonisolated static func song(_ folder: String, _ title: String, shared: Bool) -> URL? {
        func inside(_ d: URL) -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).sorted { $0.path < $1.path } }
        func songs(_ l: [URL]) -> [URL] { l.filter { LibrarySong.kinds.contains($0.pathExtension.lowercased()) } }
        let here = inside(URL(fileURLWithPath: folder)), found = songs(here)
        if shared { return found.prefix(60).first { SongTags($0)?.album == title } }
        return found.first ?? here.lazy.filter(\.hasDirectoryPath).compactMap { songs(inside($0)).first }.first   // "CD 1"
    }
}
