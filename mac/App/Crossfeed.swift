// Crossfeed for headphones: the bar's button, and the window below the bar with BAE's stage. The drawings are from BAE Sender (app/BAEPlayer.swift); the wells and the glass around them are the player's own.
// SPDX-License-Identifier: MPL-2.0
import SwiftUI

private extension Color {
    static let ink = Color.primary, soft = Color.primary.opacity(0.7), asked = Color.orange   // soft: .secondary is too pale on the glass
    static let glow = Color(red: 1.000, green: 0.420, blue: 0.341)   // BAE's --tube-glow, #ff6b57
}
private let ohms: [Int: String] = [-1: "0.1 Ω", 0: "1 Ω", 1: "10 Ω", 2: "100 Ω", 3: "1 kΩ", 4: "10 kΩ", 5: "100 kΩ", 6: "1 MΩ"]

/// The crossfeed of what plays the music, a receiver or an output of this Mac: for the button in the bar and the window over the player.
@MainActor final class Crossfeed: ObservableObject {
    static let shared = Crossfeed()
    @Published private var feed = Feed()
    @Published private var asked: Bool?   // of a receiver, until ETA's service says the same
    @Published private var askedModes: Bool?   // the button in the bar, as long
    @Published var open = false
    private var id = ""
    private var last: Task<Void, Never>?

    /// ETA's service keeps whether a receiver's is on. An output's needs Convert When Needed: it is off without it, and turns it on.
    func of(_ p: Player) -> Binding<Feed> {
        let id = p.here?.id ?? "receiver"
        return Binding(get: {
            var f = id == self.id ? self.feed : Feed.of(id)
            f.on = p.here == nil ? self.asked ?? (p.status["crossfeed"] as? String ?? "off" != "off") : f.on && self.converts
            return f
        }, set: { f in
            self.askedModes = nil
            self.id = id; self.feed = f; f.keep(id)
            self.last?.cancel(); self.asked = nil
            if p.here != nil {
                let converts = self.converts
                if f.on, !converts { UserDefaults.standard.set(true, forKey: "convert") }
                Task.detached { if f.on, !converts { Here.shared.convert(true) }; Here.shared.crossfeed() }
                return
            }
            self.asked = f.on
            self.last = Task {   // a slider moves often: one command after the other
                try? await Task.sleep(for: .milliseconds(50)); if Task.isCancelled { return }
                p.run(f.command)
                try? await Task.sleep(for: .seconds(2)); if !Task.isCancelled { self.asked = nil }
            }
        })
    }

    private var converts: Bool { UserDefaults.standard.object(forKey: "convert") as? Bool ?? true }

    /// The button in the bar: whether any of crossfeed, dither and the DSD modes is on. Without it ETA changes only what the device can't play.
    func modes(_ p: Player) -> Bool {
        if let askedModes { return askedModes }
        if of(p).wrappedValue.on { return true }
        if let id = p.here?.id { return converts && Self.dsd(id) > 0 }
        return p.status["dither"] as? String == "on" || !["auto", ""].contains(p.status["dsd"] as? String ?? "")
    }
    private static func dsd(_ id: String) -> Int { let r = (UserDefaults.standard.dictionary(forKey: "rates") ?? [:])[id] as? Int ?? 0; return r < 1000 ? r : 0 }   // 64, 128, 256: DSD; else a sample rate

    /// Off, what was chosen is kept for the next time.
    func setModes(_ p: Player, _ on: Bool) {
        let d = UserDefaults.standard, feed = of(p)
        if feed.wrappedValue.on != on { feed.wrappedValue.on = on }
        if let id = p.here?.id {
            let r = on ? d.integer(forKey: "modes dsd \(id)") : Self.dsd(id)
            if !on { d.set(r, forKey: "modes dsd \(id)") }
            if r > 0 { Task.detached { Here.shared.rate(on ? r : 0) } }
        } else {
            for (what, first) in [("dither", "on"), ("dsd", "auto")] {
                guard let now = p.status[what] as? String else { continue }
                if !on { d.set(now, forKey: "modes \(what)") }
                let to = on ? d.string(forKey: "modes \(what)") ?? first : "auto"
                if to != now { p.run("\(what) \(to)") }
            }
        }
        askedModes = on
        Task { try? await Task.sleep(for: .seconds(2)); if askedModes == on { askedModes = nil } }
    }
}

/// The headphones in the bar. A click opens crossfeed's window, and a double-click turns the sound modes on or off. They glow in the colour of BAE's effects while those are on.
struct Headphones: View {
    @ObservedObject var p: Player
    @ObservedObject private var c = Crossfeed.shared
    @AppStorage("convert") private var convert = true   // drawn again when it changes
    @State private var first: Task<Void, Never>?   // a click that may become a double-click
    @State private var was = false   // whether the window was open before it

    var body: some View {
        let on = c.modes(p), can = p.here != nil || p.status["crossfeed"] is String
        Button { click(NSApp.currentEvent.map { [.leftMouseDown, .leftMouseUp].contains($0.type) ? $0.clickCount : 1 } ?? 1, on) } label: {
            Image(systemName: "headphones").fontWeight(on ? .semibold : .regular).foregroundStyle(on ? AnyShapeStyle(Color.glow) : AnyShapeStyle(.primary)).shadow(color: on ? Color.glow.opacity(0.8) : .clear, radius: 5)
                .frame(width: 36, height: 36).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!can).opacity(can ? 1 : 0.4)
        .help("Click for crossfeed. Double-click to turn crossfeed, dither and your DSD mode \(on ? "off" : "on")")
        .accessibilityLabel("Crossfeed").accessibilityValue(on ? "On" : "Off").accessibilityAction(named: on ? "Turn Off" : "Turn On") { c.setModes(p, !on) }
    }

    /// The window waits a moment for the second click, so that a double-click doesn't make it flash. After a slow one it is again as before.
    private func click(_ count: Int, _ on: Bool) {
        if count == 2 { first?.cancel(); c.open = was; c.setModes(p, !on) }
        else if count < 2 { was = c.open; first = Task { try? await Task.sleep(for: .milliseconds(220)); if !Task.isCancelled { c.open = !was } } }
    }
}

/// The window, below the bar as what the search finds. A click beside it or Esc closes it.
struct CrossfeedOver: View {
    @ObservedObject var p: Player
    let wide: CGFloat, end: CGFloat   // from its right end to the window's
    let tint: Color, floor: Color   // the album's
    @ObservedObject private var c = Crossfeed.shared

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.clear
            if c.open {
                Color.clear.contentShape(Rectangle()).onTapGesture { c.open = false }.accessibilityHidden(true)
                let window = CrossfeedWindow(feed: c.of(p), calm: tint, wide: wide, close: { c.open = false })
                ViewThatFits(in: .vertical) { window; ScrollView { window }.scrollIndicators(.never).frame(width: wide) }   // it scrolls in a very low window
                    .modifier(OnFloor(floor: floor, round: 28))
                    .contentShape(Rectangle()).onTapGesture {}
                    .padding(.trailing, end).padding(.vertical, 6).transition(.opacity)
            }
        }.animation(.easeOut(duration: 0.15), value: c.open)
    }
}

/// Glass like that of the bar around its buttons, for icons that aren't there yet.
struct Pill: ViewModifier {
    func body(content: Content) -> some View { if #available(macOS 26, *) { content.frame(height: 36).glassEffect(.regular, in: .capsule) } else { content } }
}

/// What opens out of the bar looks like the player at the bottom: the same glass on the window's colour, so that no cover shines through it.
struct OnFloor: ViewModifier {
    let floor: Color
    var round: CGFloat = 20
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: round, style: .continuous)
        if #available(macOS 26, *) { content.clipShape(shape).glassEffect(.regular, in: shape).background(floor, in: shape) } else {
            content.background(.primary.opacity(0.12)).background(floor).clipShape(shape).overlay { shape.strokeBorder(.white.opacity(0.18)).allowsHitTesting(false) }.shadow(color: .black.opacity(0.3), radius: 14, y: 4)
        }
    }
}

// MARK: the layers
// From the back to the front: the window (OnFloor), lights in the album's colour, frosted panes that hold what is drawn or set, and clear glass on them: a lens over the chosen kind, lenses with icons, and all the drawings are made of. Clear glass never lies over other clear glass.

/// Soft lights behind the frosted panes, which would have nothing to blur without them: the album's colour, and its neighbours on both sides.
private struct Lights: View {
    let calm: Color
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ForEach([(0.12, 0.3, 0.0), (0.95, 0.42, 28), (0.3, 0.98, -24)], id: \.0) { x, y, turn in
                Circle().fill(calm).hueRotation(.degrees(turn)).frame(width: w * 0.62, height: w * 0.62).position(x: w * x, y: h * y)
            }
        }.blur(radius: 60).opacity(scheme == .dark ? 0.32 : 0.34).allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Light along the edge of glass: bright where it comes in, and again where it goes out.
private struct Edge<S: InsettableShape>: View {
    let shape: S
    var bright = 1.0
    var body: some View { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.85 * bright), .white.opacity(0.08 * bright), .white.opacity(0.45 * bright)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1).allowsHitTesting(false) }
}

/// A round lens with an icon in it: clear in the middle, thick at the rim, with the light gathered below.
private struct Lens: ViewModifier {
    let side: CGFloat
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let dark = scheme == .dark
        content.frame(width: side, height: side)
            .background {
                ZStack {
                    if #available(macOS 26, *) { Color.clear.glassEffect(.clear, in: Circle()) }
                    Circle().fill(RadialGradient(colors: [.white.opacity(dark ? 0.02 : 0.25), .white.opacity(dark ? 0.05 : 0.35), .white.opacity(dark ? 0.26 : 0.8)], center: .center, startRadius: 0, endRadius: side / 2))
                    Ellipse().fill(.white.opacity(dark ? 0.3 : 0.9)).frame(width: side * 0.5, height: side * 0.16).blur(radius: 2.5).offset(y: side * 0.33)
                    Edge(shape: Circle(), bright: dark ? 0.8 : 1)
                }.shadow(color: .black.opacity(dark ? 0.3 : 0.14), radius: 4, y: 2)
            }
    }
}

/// A frosted pane that holds what is drawn or set.
private struct Well: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let dark = scheme == .dark, shape = RoundedRectangle(cornerRadius: 14, style: .continuous)   // the window's 28 less the 14 between them
        content.padding(12).frame(maxWidth: .infinity)
            .background {
                ZStack {
                    if #available(macOS 26, *) { Color.clear.glassEffect(.regular, in: shape) } else { shape.fill(.thinMaterial) }
                    shape.fill(LinearGradient(colors: [.white.opacity(dark ? 0.1 : 0.45), .white.opacity(dark ? 0.02 : 0.15)], startPoint: .top, endPoint: .bottom))
                    Edge(shape: shape, bright: dark ? 0.45 : 1)
                }.shadow(color: .black.opacity(dark ? 0.25 : 0.08), radius: 8, y: 3)
            }
    }
}

/// Arrows from both sides, and the sound where they meet: the more crossfeed, the more of it, and in mono it is all there is. A resistor and sliders for the others, and the same hand for the sliders' icons.
private struct Glyph: View {
    let kind: String, color: Color
    static let level: [String: [Double]] = ["amount": [6, 11, 16, 22], "cutoff": [22, 22, 14, 6]]
    static let bars: [String: Int] = ["light": 1, "medium": 3, "strong": 5, "mono": 7]
    var body: some View {
        Canvas { ctx, size in
            let k = size.width / 44, thick = max(2, 1.4 / k)   // small, its lines stay as thick as those of macOS's symbols
            ctx.scaleBy(x: k, y: k)
            func line(_ points: [(Double, Double)]) {
                var p = Path(); p.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: thick, lineCap: .round, lineJoin: .round))
            }
            func bar(_ x: Double, _ y: Double, _ w: Double, _ h: Double) { ctx.fill(Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: min(w, h) / 2), with: .color(color)) }
            if let n = Self.bars[kind] {
                let half = Double(n - 1) / 2, mono = kind == "mono"
                for i in 0..<n {
                    let off = Double(i) - half, tall = mono ? 22 : 10 + 6 * half - 5 * abs(off)
                    bar(20.5 + off * 5, 14 - tall / 2, 3, tall)
                }
                if !mono {
                    for side in [-1.0, 1] {
                        let tip = 22 + side * (half * 5 + 6), back = tip + side * 3.6
                        line([(22 + side * 20, 14), (tip, 14)]); line([(back, 10.4), (tip, 14), (back, 17.6)])
                    }
                }
            } else if let tall = Self.level[kind] {
                for (i, h) in tall.enumerated() { bar(9 + Double(i) * 7.5, 25 - h, 4, h) }
            } else if kind == "delay" {   // here at once, there later
                bar(6, 3, 4, 22); bar(34, 3, 4, 22); for x in [16.0, 22, 28] { bar(x - 1.7, 12.3, 3.4, 3.4) }
            } else if kind == "source" {
                bar(5, 3, 4, 22); bar(12, 8, 4, 12); line([(22, 14), (39, 14)]); line([(33, 8), (39, 14), (33, 20)])
            } else {   // the resistor
                line([(4, 14), (9, 14), (12, 8.5), (17, 19.5), (22, 8.5), (27, 19.5), (32, 8.5), (35, 14), (40, 14)])
            }
        }.aspectRatio(44.0 / 28, contentMode: .fit).accessibilityHidden(true)
    }
}

/// The kinds on glass like the search's in the bar, and over the chosen one the glass of the library's filters (OrderSlider): click one, or drag it. It is a lens: what is below it is larger, and in the album's colour while crossfeed is on.
struct CrossfeedKinds: View {
    @Binding var feed: Feed
    let calm: Color, wide: CGFloat
    @GestureState private var moved: CGFloat?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    private let h: CGFloat = 30   // 36 with its edge, as the search

    var body: some View {
        let all = Feed.modes, w = (wide - 6) / CGFloat(all.count), start = CGFloat(all.firstIndex(of: feed.mode) ?? 0) * w, place = { (by: CGFloat) in min(max(start + by, 0), CGFloat(all.count - 1) * w) }
        let x = place(moved ?? 0), big = moved == nil ? 1 : 1.06, lens = { Capsule().frame(width: w, height: h).scaleEffect(big).offset(x: x) }
        ZStack(alignment: .leading) {
            icons(w, .ink).mask { ZStack(alignment: .leading) { Rectangle(); lens().blendMode(.destinationOut) }.compositingGroup() }
            glass.frame(width: w, height: h).scaleEffect(big).offset(x: x)
            icons(w, feed.on ? calm : .ink).brightness(feed.on && scheme == .dark ? 0.2 : 0).scaleEffect(1.2, anchor: UnitPoint(x: (x + w / 2) / (wide - 6), y: 0.5)).mask(alignment: .leading) { lens() }
        }.frame(width: wide - 6, height: h).padding(3).background { if #available(macOS 26, *) { Color.primary.opacity(scheme == .dark ? 0 : 0.09).clipShape(Capsule()).glassEffect(.regular, in: Capsule()) } else { Capsule().fill(.primary.opacity(0.09)) } }
        .accessibilityHidden(true)
        .overlay {
            HStack(spacing: 0) {
                ForEach(all, id: \.self) { m in
                    Button { choose(m) } label: { Color.clear.contentShape(Rectangle()) }.buttonStyle(.plain).frame(width: w).help(m.capitalized).accessibilityLabel(m.capitalized).accessibilityAddTraits(feed.mode == m ? .isSelected : [])
                }
            }
        }
        .contentShape(Rectangle())
        .highPriorityGesture(DragGesture(minimumDistance: 3).updating($moved) { v, m, _ in m = v.translation.width }
            .onEnded { v in let m = all[Int((place(v.translation.width) / w).rounded())]; if m != feed.mode || !feed.on { choose(m) } })
        .animation(still ? nil : .spring(duration: 0.2, bounce: 0.15), value: feed.mode).animation(still ? nil : .spring(duration: 0.2), value: moved == nil)
        .accessibilityElement(children: .contain).accessibilityLabel("Crossfeed")
    }

    /// Choosing one turns crossfeed on. A preset chosen again is as at first, but not if that only turns it on.
    private func choose(_ m: String) { var f = feed; if f.on || m != f.mode { f.pick(m) }; f.on = true; feed = f }

    private func icons(_ w: CGFloat, _ color: Color) -> some View {
        HStack(spacing: 0) { ForEach(Feed.modes, id: \.self) { Glyph(kind: $0, color: color).frame(maxWidth: 36).padding(.horizontal, 6).frame(width: w) } }.frame(height: h)
    }

    @ViewBuilder private var glass: some View {
        if #available(macOS 26, *) { Color.white.opacity(scheme == .dark ? 0.14 : 0).clipShape(Capsule()).glassEffect(.regular, in: Capsule()) } else {
            Capsule().fill(scheme == .dark ? Color(white: 0.4) : .white)
                .overlay { Capsule().strokeBorder(LinearGradient(colors: [.white.opacity(0.7), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 1) }
                .shadow(color: .black.opacity(0.22), radius: 5, y: 2)
        }
    }
}

struct CrossfeedWindow: View {
    @Binding var feed: Feed
    var calm = Color.accentColor, wide: CGFloat = 440
    var close: () -> Void = {}
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "headphones").font(.system(size: 18, weight: .semibold)).foregroundStyle(feed.on ? Color.glow : .ink).modifier(Lens(side: 36)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Crossfeed").font(.headline).accessibilityAddTraits(.isHeader)
                    Text(feed.on ? feed.mode.capitalized + (feed.adjusted ? ", adjusted. Click it again to reset" : "") : "Off. Choose one to turn it on").font(.system(size: 11)).foregroundStyle(Color.soft)
                }
            }.background { Button("Close", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
            CrossfeedKinds(feed: $feed, calm: calm, wide: wide - 28)
            if feed.mode == "resistor" {
                ResistorDrawing(below: feed.below, on: feed.on, calm: calm)
                knobs {
                    knob("Resistor", "resistor", $feed.res, 0...6, 1) { ohms[Int($0)] ?? "" }
                    knob("Source", "source", $feed.src, -1...3, 1) { ohms[Int($0)] ?? "" }
                }
            } else {
                Stage(mode: feed.mode, db: feed.db, us: feed.us, hz: feed.hz, on: feed.on, calm: calm)
                if feed.mode != "mono" {
                    knobs {
                        knob("Amount", "amount", Binding { -feed.db } set: { feed.db = -$0 }, -15 ... -1, 0.5) { "\u{2212}\((-$0).formatted()) dB" }   // more to the right
                        knob("Cutoff", "cutoff", $feed.hz, 300...2000, 10) { "\(Int($0)) Hz" }
                        knob("Delay", "delay", $feed.us, 100...700, 10) { "\(Int($0)) µs" }
                    }
                }
            }
        }.padding(14).frame(width: wide).background { Lights(calm: calm) }.tint(calm).accessibilityAction(.escape, close)
    }

    private func knobs(@ViewBuilder _ rows: () -> some View) -> some View { let r = rows(); return VStack(spacing: 10) { r }.modifier(Well()) }
    private func knob(_ name: String, _ icon: String, _ v: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ text: (Double) -> String) -> some View {
        HStack(spacing: 10) {
            Glyph(kind: icon, color: .ink).frame(width: 21).modifier(Lens(side: 34))
            VStack(spacing: 2) {
                HStack { Text(name); Spacer(); Text(text(v.wrappedValue)).fontWeight(.semibold).monospacedDigit() }.accessibilityHidden(true)   // the slider says both
                Slider(value: Binding(get: { v.wrappedValue }, set: { let n = ($0 / step).rounded() * step; if n != v.wrappedValue { v.wrappedValue = n } }), in: range)
                    .tint(name == "Delay" && v.wrappedValue > 630 ? .orange : calm).accessibilityLabel(name).accessibilityValue(text(v.wrappedValue))
            }
        }
    }
}

/// Where the drawing of a kind is: as large for each, on a frosted pane.
private struct Shown: ViewModifier {
    let name: String, value: String   // for VoiceOver
    func body(content: Content) -> some View {
        content.aspectRatio(2, contentMode: .fit).modifier(Well()).accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityValue(value)
    }
}

/// A piece of a drawing, in one 300 wide.
private struct Piece: Shape {
    let path: Path, color: Color
    init(_ path: Path, _ color: Color) { self.path = path; self.color = color }
    init(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: Color) { self.init(Path(roundedRect: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h), cornerRadius: min(w, h) / 2), color) }   // around x and y
    init(line: Path, _ w: Double, _ color: Color) { self.init(line.strokedPath(StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round)), color) }
    /// Where the light falls on it, from above and the left, or with from: -1 where it comes out again.
    func light(_ from: Double) -> Piece { Piece(path.subtracting(path.offsetBy(dx: from * 0.7, dy: from * 1.5)), color) }
    func path(in rect: CGRect) -> Path { path.applying(CGAffineTransform(scaleX: rect.width / 300, y: rect.width / 300)) }
}

/// Pieces of coloured glass: a glow around them, the glass, their colour in it, and the light on it. The colour isn't the glass's tint, which macOS takes out while another app is in front.
private struct Liquid: View {
    let pieces: [Piece]
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let dark = scheme == .dark
        ZStack {
            each { $0.fill($0.color) }.blur(radius: dark ? 9 : 3).opacity(dark ? 0.55 : 0.3).offset(y: dark ? 0 : 3)   // in the light it is the shadow of coloured glass
            if #available(macOS 26, *) { GlassEffectContainer(spacing: 0) { each { Color.clear.glassEffect(.clear, in: $0) } } }
            each { $0.fill($0.color.opacity(dark ? 0.8 : 0.7)) }
            each { $0.light(1).fill(.white.opacity(0.6)) }
            each { $0.light(-1).fill(.white.opacity(0.18)) }
        }
    }
    private func each(@ViewBuilder _ one: @escaping (Piece) -> some View) -> some View { ZStack { ForEach(pieces.indices, id: \.self) { one(pieces[$0]) } } }
}

/// How tall the bars of sound are, side by side.
private let sound: [Double] = [0.5, 0.8, 0.6, 1, 0.7, 0.9, 0.6]

/// Where the sound sits: you at the front, the speakers, and the sound in layers behind them. Delay sets the width (through a 630 µs head), amount and cutoff how many layers: two for light, four for medium, six for strong. Mono: all of it, from the one speaker.
private struct Stage: View {
    let mode: String, db: Double, us: Double, hz: Double, on: Bool, calm: Color
    private var mono: Bool { mode == "mono" }
    private var e: Double { pow(min(1, pow(10, -(mono ? 0 : db) / 20) / 0.6), 0.7) }
    private var angle: Double { asin(min(1, us / 630)) * 180 / .pi }
    private var far: Bool { !mono && us > 630 }

    var body: some View {
        let stage = mono ? "one source, full depth" : e < 0.7 ? "opening up" : e < 0.95 ? "in front of you" : "wide and deep"
        Liquid(pieces: pieces).modifier(Shown(name: "Where the sound sits", value: !on ? "Off" : mono ? stage : "\(Int(angle.rounded()))° to each side, \(stage)"))
    }

    private var pieces: [Piece] {
        let tone: Color = on ? calm : .soft
        let sinA: Double = sin(max(angle, 6) * .pi / 180), half: Double = mono ? 0 : 132 * sinA
        let rows: Double = mono ? 6 : max(1, 6 * pow(e, 2.7) * (0.6 + 0.4 * min(1, 700 / hz)))   // the last one fades in
        let bow: Double = mono ? 7 : 20 * pow(sinA, 1.3), step = 15.0
        let front: Double = 122 - max(0, 122 - 18 - step * (rows - 1) - bow - 9) / 2   // a shallow stage is in the middle of its room; 9: the top of the deepest
        var all = [Piece(150, front + 19, 13, 13, .soft)]   // you
        for side in mono ? [0.0] : [-1.0, 1] { all.append(Piece(150 + side * half, front, 20, 10, far && on ? .asked : .ink.opacity(on ? 0.85 : 0.5))) }
        for r in 0..<6 {
            let t: Double = Double(r) / 5, seen: Double = min(1, (rows - Double(r) - 0.3) / 0.7), wide: Double = mono ? 42 + 20 * t : min(144, half * (1 + 0.15 * t)), y: Double = front - 18 - step * Double(r)
            if seen <= 0 { break }
            var p = Path(); p.move(to: CGPoint(x: 150 - wide, y: y)); p.addQuadCurve(to: CGPoint(x: 150 + wide, y: y), control: CGPoint(x: 150, y: y - 2 * bow))
            all.append(Piece(line: p, 8, tone.opacity((1 - 0.65 * t) * seen)))
        }
        return all
    }
}

/// The sound of one side, the resistor it has to go through, and what is left of it on the other side.
private struct ResistorDrawing: View {
    let below: Double, on: Bool, calm: Color
    var body: some View {
        let y = 65.0, level = below < 0.05 ? "0 dB" : "\u{2212}\(Int(below.rounded())) dB"
        Liquid(pieces: pieces(y)).overlay {
            Canvas { ctx, size in
                let k = size.width / 300
                for (t, x) in [("One side", 48.0), ("Resistor", 148), ("Other side \(level)", 246)] { ctx.draw(Text(t).font(.system(size: 10.5 * k)).foregroundColor(.soft), at: CGPoint(x: x * k, y: (y + 50) * k), anchor: .center) }
            }
        }.modifier(Shown(name: "What reaches the other side", value: on ? level : "Off"))
    }

    private func pieces(_ y: Double) -> [Piece] {
        let tone: Color = on ? calm : .soft, left: Double = pow(10, -below / 40)   // half as tall at -12 dB; nothing but dots: silence
        var all: [Piece] = []
        for (i, tall) in sound.enumerated() {
            all.append(Piece(12 + Double(i) * 12, y, 7, 70 * tall, tone))
            all.append(Piece(216 + Double(i) * 12, y, 7, max(7, 70 * tall * left), tone.opacity(0.35 + 0.65 * left)))
        }
        var p = Path(); p.move(to: CGPoint(x: 98, y: y)); p.addLine(to: CGPoint(x: 112, y: y))
        for i in 0..<6 { p.addLine(to: CGPoint(x: 118 + Double(i) * 11, y: y + (i % 2 == 0 ? -14 : 14))) }
        p.addLine(to: CGPoint(x: 179, y: y)); p.addLine(to: CGPoint(x: 200, y: y))
        p.move(to: CGPoint(x: 192, y: y - 8)); p.addLine(to: CGPoint(x: 200, y: y)); p.addLine(to: CGPoint(x: 192, y: y + 8))
        all.append(Piece(line: p, 5, .ink.opacity(on ? 0.85 : 0.5)))
        return all
    }
}
