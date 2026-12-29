// The BAE add-on, the window's side: getting it, its settings for each of this Mac's outputs, and its part of the DSP window. What it does to the sound is in Output.c's process (bae/tone.h),
// and only there its library is loaded. SPDX-License-Identifier: MIT
import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// BAE's Tone for one output.
struct BaeTone: Codable, Equatable {
    var on = false, kept = Data(), file = "", name = ""   // kept: bae_settings; file: the impulse response's, in the folder for add-ons; name: what the user's own was called

    var settings: bae_settings {
        get { var s = bae_first(); if kept.count == MemoryLayout<bae_settings>.size { withUnsafeMutableBytes(of: &s) { _ = kept.copyBytes(to: $0) } }; return s }
        set { kept = withUnsafeBytes(of: newValue) { Data($0) } }
    }
    static func of(_ id: String) -> BaeTone { UserDefaults.standard.data(forKey: "bae \(id)").flatMap { try? JSONDecoder().decode(BaeTone.self, from: $0) } ?? BaeTone() }
    func keep(_ id: String) { UserDefaults.standard.set(try? JSONEncoder().encode(self), forKey: "bae \(id)") }

    var hex: String { withUnsafeBytes(of: settings) { $0.map { String(format: "%02x", $0) }.joined() } }
    init() {}
    /// On, and allowed to: as crossfeed, it needs Convert When Needed.
    var runs: Bool { on && UserDefaults.standard.object(forKey: "convert") as? Bool ?? true }
    /// After "play bae ".
    var command: String {
        let wav = Bae.folder.deletingLastPathComponent().appending(path: file).path
        return runs ? "on\t\(Bae.folder.path)\t\(hex)\t\(file.isEmpty ? "" : wav)" : "off"
    }
}

@MainActor final class Bae: ObservableObject {
    static let shared = Bae()
    nonisolated(unsafe) static var folder = MetaEngine.folder.appending(path: "bae"), release = URL(string: "https://github.com/\(BAE_ADDON_REPO)/releases/download/\(BAE_ADDON_TAG)\(BAE_ADDON_VERSION)")!   // the test has its own

    @Published private(set) var there = false
    @Published private(set) var looked = false   // there says so
    @Published private(set) var old = false   // from another release than this player's
    @Published private(set) var getting = false
    @Published var error: String?
    @Published private(set) var response = ""   // what the library says of the file
    @Published private var tone = BaeTone()
    private var id: String?
    private var sending = false, again = false

    // MARK: getting it

    /// Whether it is there, and ETA's.
    func look() { Task { await seen() } }
    private func seen() async {
        let (t, o) = await Task.detached { () -> (Bool, Bool) in
            let t = addon_bad(Self.folder.path, nil) == nil
            return (t, t && (try? String(contentsOf: Self.folder.appending(path: "version"), encoding: .utf8)) != BAE_ADDON_VERSION)
        }.value
        if t != there { there = t }
        if o != old { old = o }
        if !looked { looked = true }
    }
    /// Only when the user presses the button.
    func get() {
        guard !getting else { return }
        getting = true; error = nil
        Task { error = await Self.download(); await seen(); getting = false }
    }
    nonisolated static func download() async -> String? {
        let c = URLSessionConfiguration.ephemeral   // no cookies, nothing kept, and no name of this Mac or its system
        c.httpAdditionalHeaders = ["User-Agent": "ETA-Player ( https://github.com/etaaudio/ETA )", "Accept-Language": "en"]
        c.timeoutIntervalForRequest = 15
        let session = URLSession(configuration: c), files = FileManager.default, new = folder.deletingLastPathComponent().appending(path: "bae.new")
        defer { session.finishTasksAndInvalidate() }
        func inUse() -> String? { files.fileExists(atPath: folder.path) && Here.shared.baeRuns ? "The BAE add-on is in use. Turn BAE off, then try again." : nil }   // as addon_install says on Windows, which can't swap it then
        if let no = inUse() { return no }
        do {
            addon_drop(new.path)
            try files.createDirectory(at: new, withIntermediateDirectories: true)
            for name in ["SHA256SUMS", "SHA256SUMS.sig", BAE_ADDON_LIB] {
                let (bytes, r) = try await session.bytes(from: release.appending(path: name)), code = (r as? HTTPURLResponse)?.statusCode ?? 200
                guard code == 200 else { addon_drop(new.path); return code == 404 ? "BAE can't be downloaded yet. Try again later." : "GitHub sent an error (\(code)). Try again later." }
                var all: [UInt8] = []
                for try await b in bytes {
                    all.append(b)
                    if all.count > BAE_ADDON_MOST { addon_drop(new.path); return "GitHub sent a file that is too large. Try again later." }
                }
                try Data(all).write(to: new.appending(path: name))
            }
            try Data(BAE_ADDON_VERSION.utf8).write(to: new.appending(path: "version"))
            if let no = inUse() { addon_drop(new.path); return no }   // turned on meanwhile
            return addon_install(new.path, folder.path, nil).map { String(cString: $0) }   // it checks them, and keeps the one that is there if they aren't right
        } catch {
            addon_drop(new.path)
            guard let e = error as? URLError else { return "Couldn't save BAE on this Mac." }
            return [.notConnectedToInternet, .cannotFindHost, .networkConnectionLost, .dnsLookupFailed].contains(e.code) ? "No internet connection." : "GitHub isn't answering. Try again later."
        }
    }

    // MARK: its settings

    private static var converts: Bool { UserDefaults.standard.object(forKey: "convert") as? Bool ?? true }
    /// An output's. As crossfeed, it needs Convert When Needed: it is off without it, and turns it on.
    func of(_ id: String) -> Binding<BaeTone> {
        Binding(get: { var t = id == self.id ? self.tone : BaeTone.of(id); t.on = t.on && Self.converts; return t }, set: { t in
            let fresh = t.on && !Self.converts
            if t.on { self.error = nil }
            self.id = id; self.tone = t; t.keep(id)
            Crossfeed.shared.objectWillChange.send()   // the button in the bar
            if fresh { UserDefaults.standard.set(true, forKey: "convert"); Task.detached { Here.shared.convert(true) } }
            self.send()
        })
    }
    /// One command after the other, and then once more if something was changed meanwhile: a slider moves often.
    private func send() {
        if sending { again = true; return }
        sending = true
        Task {
            repeat { again = false; await Task.detached { Here.shared.bae() }.value } while again
            sending = false
        }
    }
    /// What Output.c's process said to an output's settings.
    func heard(_ r: [String: Any], _ id: String) {
        if r["ok"] as? Bool == true {
            response = r["response"] as? String ?? ""
            if let no = r["no_response"] as? String { error = no }
            return
        }
        error = r["error"] as? String ?? "BAE didn't start."
        var t = id == self.id ? tone : BaeTone.of(id)
        t.on = false; t.keep(id)
        if id == self.id { tone = t }
        Crossfeed.shared.objectWillChange.send()
    }

    func paste(_ id: String) {
        let link = (NSPasteboard.general.string(forType: .string) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !link.isEmpty, link.utf8.count < 4000, !link.contains(where: { $0.isNewline || $0 == "\t" }) else { error = "Copy a BAE preset link first."; return }
        ask("preset\t\(Self.folder.path)\t\(link)", "settings") { hex in
            let bytes = stride(from: 0, to: hex.utf8.count - 1, by: 2).compactMap { UInt8(hex.dropFirst($0).prefix(2), radix: 16) }
            var preset = BaeTone(), t = self.of(id).wrappedValue
            preset.kept = Data(bytes)
            var now = t.settings, new = preset.settings
            bae_take(&now, &new)
            t.settings = now; self.of(id).wrappedValue = t
        }
    }
    func copy(_ id: String) {
        ask("link\t\(Self.folder.path)\t\(of(id).wrappedValue.hex)", "link") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString($0, forType: .string) }
    }
    private func ask(_ cmd: String, _ key: String, _ then: @escaping (String) -> Void) {
        error = nil
        Task {
            let r = await Task.detached { let r = Here.shared.bae(cmd); return (r[key] as? String, r["error"] as? String) }.value
            if let v = r.0 { then(v) } else { error = r.1 ?? "BAE didn't answer." }
        }
    }

    /// A copy in the folder for add-ons, so that it stays when the user's own is moved.
    func choose(_ id: String) {
        let o = NSOpenPanel()
        o.allowedContentTypes = [.wav]
        o.message = "A mono or stereo WAV of up to 10 seconds: a room, or a correction for headphones or speakers."
        guard o.runModal() == .OK, let from = o.url else { return }
        error = nil
        let name = "bae-response-\(UUID().uuidString).wav", to = Self.folder.deletingLastPathComponent().appending(path: name)
        guard let size = try? from.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Int(BAE_IR_MAX_BYTES) else { error = "The impulse response can't be read, or is larger than 16 MB."; return }
        do { try FileManager.default.copyItem(at: from, to: to) } catch { self.error = "The impulse response couldn't be copied."; return }
        response(id, name, from.lastPathComponent)
    }
    func response(_ id: String, _ file: String, _ name: String) {
        var t = of(id).wrappedValue
        if !t.file.isEmpty { try? FileManager.default.removeItem(at: Self.folder.deletingLastPathComponent().appending(path: t.file)) }
        (t.file, t.name) = (file, name)
        of(id).wrappedValue = t
    }
}

/// BAE's part of the DSP window: its switch, and one pane for each effect (bae/controls.h has what is in them).
struct BaeControls: View {
    let id: String, calm: Color, stopped: Bool
    @ObservedObject private var b = Bae.shared

    var body: some View {
        let t = b.of(id), on = t.wrappedValue.on
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: Binding(get: { on }, set: { t.wrappedValue.on = $0; UserDefaults.standard.removeObject(forKey: "modes bae \(id)") })) {   // chosen here: DSP's double-click has nothing of it to bring back
                 Text("BAE").font(.headline).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).controlSize(.small)
            Label("Start with the volume low. BAE can be loud.", systemImage: "speaker.wave.3.fill").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            if on, stopped { Text("BAE stopped: the add-on made a sound that isn't one. The music plays on without it. Turn BAE off and on to try again.").font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
            if on {
                HStack { Button("Paste Preset Link") { b.paste(id) }; Button("Copy Preset Link") { b.copy(id) } }.controlSize(.small)
            }
        }.modifier(Well())
        if on {
            ForEach(Self.groups, id: \.name) { g in
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(g.rows.filter { var s = t.wrappedValue.settings; return bae_shown(&s, Int32($0)) }, id: \.self) { i in
                        Control(tone: t, i: i, calm: calm)
                        if g.name == "Convolution", i == g.rows[0], t.wrappedValue.settings.conv_on != 0 { file(t.wrappedValue) }
                    }
                }.modifier(Well())
            }
        }
    }

    private func file(_ t: BaeTone) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(t.file.isEmpty ? "No impulse response" : t.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
                if !t.file.isEmpty { Button("Remove") { b.response(id, "", "") } }
                Button(t.file.isEmpty ? "Choose…" : "Replace…") { b.choose(id) }
            }.controlSize(.small)
            Text(t.file.isEmpty ? "Convolution needs a WAV file: the sound of a room, or a correction for headphones or speakers." : b.response).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    static let groups: [(name: String, rows: [Int])] = {
        var all: [(name: String, rows: [Int])] = []
        var i = 0
        while let c = bae_control_at(Int32(i)) {
            let name = String(cString: c.pointee.group)
            if all.last?.name == name { all[all.count - 1].rows.append(i) } else { all.append((name, [i])) }
            i += 1
        }
        return all
    }()

    private struct Control: View {
        @Binding var tone: BaeTone
        let i: Int, calm: Color

        var body: some View {
            let c = bae_control_at(Int32(i))!, name = String(cString: c.pointee.name)
            var s = tone.settings
            let v = bae_get(&s, c), says = Self.text { bae_says(&s, c, $0, $1) != nil }
            switch c.pointee.kind {
            case BAE_SWITCH:
                Toggle(isOn: Binding(get: { v != 0 }, set: { put(c, $0 ? 1 : 0) })) { Text(name).font(.headline).frame(maxWidth: .infinity, alignment: .leading) }.toggleStyle(.switch).controlSize(.small)
            case BAE_CHOICE:
                HStack {
                    Text(name).frame(maxWidth: .infinity, alignment: .leading).accessibilityHidden(true)
                    Picker(name, selection: Binding(get: { Int(v) }, set: { put(c, Double($0)) })) {
                        ForEach(0...Int(c.pointee.to), id: \.self) { w in Text(Self.text { bae_word(c, Int32(w), $0, $1) }).tag(w) }
                    }.labelsHidden().fixedSize()
                }
            default:
                VStack(spacing: 2) {
                    HStack { Text(name); Spacer(); Text(says).fontWeight(.semibold).monospacedDigit() }.accessibilityHidden(true)   // the slider says both
                    Slider(value: Binding(get: { bae_place(c, v) }, set: { put(c, bae_from_place(c, $0)) }), in: 0...1).tint(calm).accessibilityLabel(name).accessibilityValue(says)
                }
            }
        }
        /// A slider says the same step many times: only a new one goes out.
        private func put(_ c: UnsafePointer<bae_control>, _ v: Double) { var s = tone.settings, t = tone; bae_put(&s, c, v); t.settings = s; if t != tone { tone = t } }
        private static func text(_ write: (UnsafeMutablePointer<CChar>, Int) -> Bool) -> String { var b = [CChar](repeating: 0, count: 60); return write(&b, b.count) ? String(cString: b) : "" }
    }
}
