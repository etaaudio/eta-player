// ETA's page, For You: what plays and what comes next, the moods, and the listener's own numbers from the listening log. And the rings, there and in the bar. SPDX-License-Identifier: MIT
import SwiftUI

struct ForYou: View {
    @ObservedObject var p: Player
    @ObservedObject var c: Chooser
    @ObservedObject private var log = ListeningLog.shared
    let empty: Bool, reads: String?   // the library has no folders; what it is busy with
    let told: String?                 // what became of a drop
    let drop: ([URL]) -> Void, add: () -> Void, covers: () -> Void, artist: (String) -> Void
    @State private var dropping = false
    @AppStorage("albumArt") private var art = true
    @Environment(\.colorScheme) private var scheme

    private let side = EdgeInsets(top: 0, leading: 28, bottom: 0, trailing: 28)
    /// The song that plays, on its way or last, then what comes.
    private var rows: ArraySlice<MusicList.Row> { p.list.rows[(p.list.at ?? 0)...] }
    private var top: Track? { p.shown.flatMap { $0.station == nil ? $0 : nil } ?? rows.first?.track }

    var body: some View {
        List {
            if !nothing {
                VStack(alignment: .leading, spacing: 18) {
                    if let top { header(top) }
                    MoodRow(p: p, c: c)
                    says
                }.padding(.horizontal, 28).padding(.vertical, 16).frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle()).onTapGesture(perform: covers).listRowSeparator(.hidden).listRowInsets(EdgeInsets())
                ForEach(rows) { r in row(r).listRowInsets(side) }
            }
        }
        .listStyle(.inset).scrollContentBackground(.hidden)
        .overlay { if nothing { none } }
        .dropDestination(for: URL.self) { u, _ in drop(u); return true } isTargeted: { dropping = $0 }
        .overlay { if dropping { over } }
    }

    // MARK: with no songs

    private var nothing: Bool { rows.isEmpty && top == nil }
    @ViewBuilder private var none: some View {
        if empty {
            ContentUnavailableView {
                Label("Add your music", systemImage: "music.note.list")
            } description: {
                Text("ETA makes this list from your library, which is still empty. Add your music folder, or drop it here.\nETA Player plays FLAC, ALAC, WAV, AIFF, CAF, MP3, AAC and WMA. DSF and DFF are in beta.")
            } actions: { Button("Add Music…", action: add).buttonStyle(.borderedProminent) }
        } else if p.list.question != nil || reads != nil { ProgressView(reads ?? "Choosing songs…") } else {
            ContentUnavailableView {
                Label("No songs to choose from", systemImage: "music.note.list")
            } description: { Text(c.note ?? "ETA found no songs in your library.") } actions: { Button("Add Music…", action: add) }
        }
    }

    private var over: some View {
        Text("Songs play right away. Folders join your library. ETA's list stays as it is.").font(.headline).padding(.horizontal, 20).padding(.vertical, 12).background(.regularMaterial, in: Capsule())
            .frame(maxWidth: .infinity, maxHeight: .infinity).overlay { RoundedRectangle(cornerRadius: 8).stroke(.tint, lineWidth: 3).padding(4) }.allowsHitTesting(false)
    }

    // MARK: the top

    /// The album of the song that plays, large.
    private func header(_ t: Track) -> some View {
        let playing = p.player != nil && !p.paused
        return HStack(spacing: 32) {
            if art { CoverView(url: t.url, side: 230).shadow(color: .black.opacity(0.35), radius: 14, y: 8).onTapGesture {} }
            VStack(alignment: .leading, spacing: 4) {
                Group {   // a click beside these leads to the library, one on them doesn't
                    Text(t.title).font(.system(size: 28, weight: .bold)).lineLimit(2)
                    if !t.artist.isEmpty { Button(t.artist) { artist(t.artist) }.buttonStyle(.plain).help("Show only this artist in the library").font(.system(size: 24)).lineLimit(1) }
                    if !t.album.isEmpty { Text(t.album).font(.title3).foregroundStyle(.secondary).lineLimit(1) }
                }.onTapGesture {}
                HStack(spacing: 12) {
                    Button { p.playPause() } label: {
                        Label(playing ? "Pause" : "Play", systemImage: playing ? "pause.fill" : "play.fill").font(.title3.weight(.semibold))
                            .foregroundStyle(scheme == .dark ? .black : .white).frame(width: 130, height: 36).background(.primary, in: Capsule())
                    }
                    Button(action: add) {
                        Image(systemName: "plus").font(.title3.weight(.semibold)).frame(width: 36, height: 36).background(.primary.opacity(0.12), in: Circle())
                    }.help("Play songs, or add folders to your library").accessibilityLabel("Add Music")
                }.buttonStyle(.plain).padding(.top, 20)
                numbers.font(.callout).foregroundStyle(.secondary).padding(.top, 14)
            }
            Spacer(minLength: 0)
        }
    }

    /// Today's, from the listening log. Without a log it says so: a 0 would look like a number.
    @ViewBuilder private var numbers: some View {
        if log.paused {
            HStack(spacing: 8) { Text("No numbers: the listening log is paused."); Button("Resume") { log.pause(false) }.buttonStyle(.link) }
        } else if let d = log.today() {
            VStack(alignment: .leading, spacing: 2) {
                Text("Today: \(MenuBarPanel.time(d.time)), \(d.songs) song\(d.songs == 1 ? "" : "s") played").foregroundStyle(.primary)
                Text(d.heard + d.skipped == 0 ? "None of ETA's choices has ended yet today" : "ETA's choices: \(d.heard) heard to the end, \(d.skipped) skipped")
            }.monospacedDigit().accessibilityElement(children: .combine)
        } else { Text("No numbers yet: the listening log is empty. It is kept only on this Mac.") }
    }

    @ViewBuilder private var says: some View {
        if let s = told ?? c.note { Text(s).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
    }

    // MARK: the songs

    private func row(_ r: MusicList.Row) -> some View {
        let t = r.track, now = t.id == (p.starting ?? p.playing)?.id
        return Button { if let i = p.list.rows.firstIndex(where: { $0.id == r.id }) { p.play(row: i) } } label: {
            HStack(spacing: 14) {
                Group {
                    if now { Image(systemName: p.paused ? "pause.fill" : "speaker.wave.2.fill").accessibilityLabel(p.paused ? "Paused" : "Playing") }
                    else if r.mood != nil { Rings().stroke(.secondary, style: StrokeStyle(lineWidth: 1.2, lineCap: .round)).frame(width: 14, height: 14).help("ETA chose this song").accessibilityLabel("ETA's choice") }
                }.frame(width: 26)
                if art { CoverView(url: t.url, side: 40) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(t.title).fontWeight(now ? .semibold : .regular).foregroundStyle(t.playable ? .primary : .secondary)
                    let more = [t.artist, r.why ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !more.isEmpty { Text(more).font(.callout).foregroundStyle(.secondary) }
                }.frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
                Text(t.album).foregroundStyle(.secondary).frame(maxWidth: 190, alignment: .leading)
                played(t).font(.callout).foregroundStyle(.secondary).frame(width: 150, alignment: .leading)
                Text(t.format).foregroundStyle(t.playable ? .secondary : .tertiary).frame(width: 92, alignment: .leading)
                Text(mmss(t.seconds)).monospacedDigit().foregroundStyle(.secondary).frame(width: 44, alignment: .trailing)
            }.lineLimit(1).frame(minHeight: 52).contentShape(Rectangle())
        }.buttonStyle(.plain).help(now ? "" : "Play this song. The list goes on from here")
    }

    /// Nothing while there is no log to go by.
    @ViewBuilder private func played(_ t: Track) -> some View {
        if let n = log.played(t) { Text("\(n.plays) play\(n.plays == 1 ? "" : "s"), \(Self.day(n.last))").monospacedDigit() }
        else if log.today() != nil { Text("No plays yet").foregroundStyle(.tertiary) }
    }
    static func day(_ d: Date, _ now: Date = .now) -> String {
        let c = Calendar.current
        if c.isDate(d, inSameDayAs: now) { return "last today" }
        if let y = c.date(byAdding: .day, value: -1, to: now), c.isDate(d, inSameDayAs: y) { return "last yesterday" }
        return "last \(d.formatted(c.isDate(d, equalTo: now, toGranularity: .year) ? .dateTime.month(.abbreviated).day() : .dateTime.month(.abbreviated).day().year()))"
    }
}

// MARK: - The rings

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

/// Their colour says whether the song that plays is ETA's choice. The same in both places.
struct RingsMark: View {
    @ObservedObject var p: Player
    var side: CGFloat = 20
    static func on(_ p: Player) -> Bool { (p.starting ?? p.playing).map { t in p.list.rows.contains { $0.id == t.id && $0.mood != nil } } ?? false }
    var body: some View { Rings().stroke(Self.on(p) ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary), style: StrokeStyle(lineWidth: 1.6, lineCap: .round)).frame(width: side, height: side) }
}

/// On ETA's page: the rings, and the moods beside them.
struct MoodRow: View {
    @ObservedObject var p: Player
    @ObservedObject var c: Chooser

    var body: some View {
        HStack(spacing: 8) {
            RingsMark(p: p).padding(.trailing, 4).accessibilityHidden(true)
            ForEach(Mood.allCases, id: \.self) { m in
                let on = m == c.mood
                Button { c.choose(m) } label: {
                    Text(m.title).fontWeight(on ? .semibold : .regular).padding(.horizontal, 14).frame(height: 30).background(.primary.opacity(on ? 0.2 : 0.07), in: Capsule()).contentShape(Capsule())
                }.accessibilityAddTraits(on ? .isSelected : []).help(m.help)
            }
            if p.list.question != nil { ProgressView().controlSize(.small).accessibilityLabel("Choosing songs") }
        }.buttonStyle(.plain).accessibilityElement(children: .contain).accessibilityLabel("Mood")
    }
}

private extension Mood { var help: String { self == .shuffle ? "Any song of your library comes next" : "Other songs come next. The one that plays goes on" } }

/// In the bar: the rings, and a click shows the moods.
struct RingsButton: View {
    @ObservedObject var p: Player
    @ObservedObject var c: Chooser
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: { RingsMark(p: p).frame(width: 36, height: 36).contentShape(Rectangle()) }
            .buttonStyle(.plain).help("What ETA plays next: \(c.mood.title)").accessibilityLabel("What ETA plays next").accessibilityValue(c.mood.title)
            .popover(isPresented: $open, arrowEdge: .bottom) { RingsMenu(p: p, c: c) }
    }
}

struct RingsMenu: View {
    @ObservedObject var p: Player
    @ObservedObject var c: Chooser

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Play Next").font(.headline)
                Spacer(minLength: 8)
                if p.list.question != nil { ProgressView().controlSize(.small).accessibilityLabel("Choosing songs") }
            }.frame(height: 24).padding(.horizontal, 8)
            ForEach(Mood.allCases, id: \.self) { m in
                if m == .shuffle { Divider().padding(.horizontal, 8).padding(.vertical, 4) }
                RingsRow(title: m.title, chosen: m == c.mood) { c.choose(m) }
            }
            if let note = c.note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8).padding(.top, 6) }
        }.padding(8).frame(width: 230)
    }
}

struct RingsRow: View {
    let title: String, chosen: Bool, act: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: act) {
            HStack {
                Text(title)
                Spacer(minLength: 8)
                if chosen { Image(systemName: "checkmark").font(.caption.weight(.semibold)).accessibilityHidden(true) }
            }.padding(.horizontal, 8).frame(height: 26).contentShape(Rectangle())
                .background(Color.primary.opacity(over ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
