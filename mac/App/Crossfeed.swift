// Crossfeed for headphones: the bar's button, and the window below the bar with BAE's stage. The drawings are from BAE Sender (app/BAEPlayer.swift); the wells and the glass around them are the player's own.
// SPDX-License-Identifier: MPL-2.0
import SwiftUI

private extension Color {
    static let ink = Color.primary, soft = Color.primary.opacity(0.7), asked = Color.orange, groove = Color.primary.opacity(0.15)   // soft: .secondary is too pale on the glass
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
// Three, from the back to the front: the window (OnFloor), wells sunk into it that hold what is drawn or set, and glass on top: the icons, the readouts and the point on the curve.
// What is glass never holds other glass, and what is drawn never is glass.

/// Sunk into the window: its edge is dark at the top and light at the bottom, the other way round than that of glass.
private struct Well: ViewModifier {
    @Environment(\.colorScheme) private var scheme
    func body(content: Content) -> some View {
        let dark = scheme == .dark, shape = RoundedRectangle(cornerRadius: 14, style: .continuous)   // the window's 28 less the 14 between them
        content.padding(12).frame(maxWidth: .infinity).background(.black.opacity(dark ? 0.22 : 0.07), in: shape)
            .overlay { shape.strokeBorder(LinearGradient(colors: [.black.opacity(dark ? 0.3 : 0.12), .white.opacity(dark ? 0.14 : 0.6)], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false) }
    }
}

/// On top: glass, as macOS draws it. Before macOS 26 a pale plate with a light rim.
private struct Glassed<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color?, presses = false
    func body(content: Content) -> some View {
        if #available(macOS 26, *) { content.glassEffect(.regular.tint(tint).interactive(presses), in: shape) } else {
            content.background(tint ?? Color.primary.opacity(0.14), in: shape)
                .overlay { shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.1)], startPoint: .top, endPoint: .bottom), lineWidth: 1).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
        }
    }
}

/// Glass beside other glass, which macOS draws at once. Pieces nearer than 4 would flow together.
private struct Together<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { if #available(macOS 26, *) { GlassEffectContainer(spacing: 4) { content } } else { content } }
}

/// The two sides as two clear discs: the more of each goes to the other, the more they overlap, and in mono they are one. A resistor and sliders for the others.
private struct Glyph: View {
    let kind: String, color: Color
    static let apart: [String: Double] = ["light": 5.2, "medium": 3.6, "strong": 2, "mono": 0]
    var body: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 24, y: size.width / 24)
            let round = StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round)
            func dot(_ x: Double, _ y: Double, _ r: Double) -> Path { Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)) }
            if let d = Self.apart[kind] {
                for x in d == 0 ? [12.0] : [12 - d, 12 + d] {
                    ctx.fill(dot(x, 12, 6), with: .color(color.opacity(d == 0 ? 0.7 : 0.35)))
                    ctx.stroke(dot(x, 12, 6), with: .linearGradient(Gradient(colors: [color, color.opacity(0.5)]), startPoint: CGPoint(x: x, y: 6), endPoint: CGPoint(x: x, y: 18)), lineWidth: 1.3)
                }
            } else if kind == "resistor" {
                var zig = Path(); zig.move(to: CGPoint(x: 4, y: 12))
                for i in 0..<5 { zig.addLine(to: CGPoint(x: 7 + Double(i) * 2.5, y: i % 2 == 0 ? 7.5 : 16.5)) }
                zig.addLine(to: CGPoint(x: 20, y: 12)); ctx.stroke(zig, with: .color(color), style: round)
                for x in [3.0, 21] { ctx.fill(dot(x, 12, 2.2), with: .color(color)) }
            } else {
                for (y, x) in [(6.5, 15.5), (12, 8), (17.5, 13)] {
                    var line = Path(); line.move(to: CGPoint(x: 3.5, y: y)); line.addLine(to: CGPoint(x: 20.5, y: y))
                    ctx.stroke(line, with: .color(color.opacity(0.45)), style: round); ctx.fill(dot(x, y, 2.5), with: .color(color))
                }
            }
        }.aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }
}

/// An icon on a disc of glass: a symbol of macOS, or the resistor's.
private struct Puck: View {
    let icon: String
    var side: CGFloat = 32, color = Color.ink
    var body: some View {
        Group { if icon == "resistor" { Glyph(kind: icon, color: color).frame(width: side * 0.56) } else { Image(systemName: icon).font(.system(size: side * 0.44, weight: .medium)).foregroundStyle(color) } }
            .frame(width: side, height: side).modifier(Glassed(shape: Circle())).accessibilityHidden(true)
    }
}

/// One thing the drawing says, in words, on a plate of glass over it.
private struct Readout: View {
    let icon: String, name: String, value: String
    var color = Color.ink
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(Color.soft)
            VStack(alignment: .leading, spacing: 0) {
                Text(name).font(.system(size: 10)).foregroundStyle(Color.soft)
                Text(value).font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(color)
            }.lineLimit(1).minimumScaleFactor(0.7)
        }.padding(.horizontal, 11).frame(height: 40).modifier(Glassed(shape: RoundedRectangle(cornerRadius: 12, style: .continuous))).accessibilityElement(children: .combine)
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
                Puck(icon: "headphones", color: feed.on ? .glow : .ink)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Crossfeed").font(.headline).accessibilityAddTraits(.isHeader)
                    Text(feed.on ? feed.mode.capitalized : "Off. Choose one to turn it on").font(.system(size: 11)).foregroundStyle(Color.soft)
                }
            }.background { Button("Close", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
            ViewThatFits(in: .horizontal) { kinds(named: true); kinds(named: false) }
            if feed.mode == "resistor" {
                ResistorDrawing(res: feed.res, src: feed.src, below: feed.below, on: feed.on, calm: calm)
                knobs {
                    knob("Resistor", "resistor", $feed.res, 0...6, 1) { ohms[Int($0)] ?? "" }
                    knob("Source", "amplifier", $feed.src, -1...3, 1) { ohms[Int($0)] ?? "" }
                }
            } else {
                Stage(mode: feed.mode, db: feed.db, us: feed.us, hz: feed.hz, on: feed.on, calm: calm)
                if feed.mode != "mono" {
                    knobs {
                        knob("Amount", "arrow.left.arrow.right", own($feed.db), 1...15, 0.5) { "\u{2212}\($0.formatted()) dB" }
                        knob("Cutoff", "waveform.path", own($feed.hz), 300...2000, 10) { "\(Int($0)) Hz" }
                        knob("Delay", "timer", own($feed.us), 100...700, 10) { "\(Int($0)) µs" }
                    }
                }
            }
        }.padding(14).frame(width: wide).tint(calm).accessibilityAction(.escape, close)
    }

    /// A tile of glass for each, the chosen one in the album's colour. Choosing one turns crossfeed on. Without room for the names, the one chosen stands at the top.
    private func kinds(named: Bool) -> some View {
        Together {
            HStack(spacing: 8) {
                ForEach(Feed.modes, id: \.self) { m in
                    let on = feed.mode == m, lit = on && feed.on
                    Button { var f = feed; f.pick(m); f.on = true; feed = f } label: {
                        VStack(spacing: 4) {
                            Glyph(kind: m, color: lit ? (scheme == .dark ? .black : .white) : .ink).frame(width: 24).frame(maxWidth: .infinity).frame(height: 38)
                                .modifier(Glassed(shape: RoundedRectangle(cornerRadius: 12, style: .continuous), tint: lit ? calm : on ? Color.ink.opacity(0.25) : nil, presses: true))
                            if named { Text(m.capitalized).font(.system(size: 11, weight: on ? .semibold : .regular)).foregroundStyle(on ? Color.ink : .soft).fixedSize() }
                        }.frame(maxWidth: .infinity).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(m.capitalized).accessibilityLabel(m.capitalized).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Crossfeed")
    }

    /// Moving a preset's slider makes it Custom.
    private func own(_ v: Binding<Double>) -> Binding<Double> { Binding(get: { v.wrappedValue }, set: { v.wrappedValue = $0; feed.mode = "custom" }) }
    private func knobs(@ViewBuilder _ rows: () -> some View) -> some View { let r = rows(); return Together { VStack(spacing: 10) { r } }.modifier(Well()) }
    private func knob(_ name: String, _ icon: String, _ v: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ text: (Double) -> String) -> some View {
        HStack(spacing: 10) {
            Puck(icon: icon)
            VStack(spacing: 2) {
                HStack { Text(name); Spacer(); Text(text(v.wrappedValue)).fontWeight(.semibold).monospacedDigit() }.accessibilityHidden(true)   // the slider says both
                Slider(value: Binding(get: { v.wrappedValue }, set: { let n = ($0 / step).rounded() * step; if n != v.wrappedValue { v.wrappedValue = n } }), in: range)
                    .tint(name == "Delay" && v.wrappedValue > 630 ? .orange : calm).accessibilityLabel(name).accessibilityValue(text(v.wrappedValue))
            }
        }
    }
}

/// Where the sound sits. Delay sets the width (through a 630 µs head), amount
/// how far sound leaves the head, cutoff how deep the stage goes.
private struct Stage: View {
    let mode: String, db: Double, us: Double, hz: Double, on: Bool, calm: Color
    static let dots: [(Double, Double)] = [(-0.95, 0.15), (-0.6, 0.55), (-0.3, 0.95), (0, 0.3), (0.05, 0.75), (0.35, 1), (0.65, 0.45), (0.9, 0.1),
        (-0.15, 0.05), (0.5, 0.8), (-0.8, 0.85), (0.2, 0.5), (-0.45, 0.25), (0.8, 0.7), (-0.05, 0.55)]

    private var mono: Bool { mode == "mono" }
    private var e: Double { pow(min(1, pow(10, -(mono ? 0 : db) / 20) / 0.6), 0.7) }
    private var angle: Double { asin(min(1, us / 630)) * 180 / .pi }
    private var far: Bool { !mono && us > 630 }

    var body: some View {
        let width = e < 0.05 ? "Between your ears" : mono ? "Centre" : "±\(Int(angle.rounded()))°"
        let stage = !on ? "Off" : e < 0.05 ? "Inside your head" : mono ? "One source, full depth" : e < 0.6 ? "Opening up" : "Wide and deep"
        drawing.padding(.top, 28).overlay(alignment: .top) {   // the top of the stage reaches between the readouts
            HStack(spacing: 8) {
                Readout(icon: "arrow.left.and.right", name: "Width", value: width, color: far && on ? .asked : on ? .ink : .soft)
                Spacer(minLength: 0)
                Readout(icon: "square.stack.3d.up", name: "Stage", value: stage, color: on ? .ink : .soft)
            }
        }.modifier(Well()).accessibilityElement(children: .contain).accessibilityLabel("Where the sound sits")
    }

    private var drawing: some View {
        GeometryReader { geo in
            let k = geo.size.width / 300
            Canvas { ctx, _ in
                ctx.scaleBy(x: k, y: k)
                let m = mono ? 1.0 : 0
                let dull = min(1, 700 / hz)
                let cx = 150.0, front = 146.0, deep = 88.0, sq = 18.0
                let sinA = sin(max(angle, 6) * .pi / 180)
                let half = mono ? 16 : 132 * sinA, depth = mono ? deep : deep * e * (0.6 + 0.4 * dull)
                let hw = { (t: Double) in min(146, half * 1.12 * (1 + 0.25 * t)) }, back = front - depth
                let bow = mono ? 0 : e * 40 * pow(sinA, 1.3)
                let yAt = { (base: Double, pan: Double, t: Double) in base - bow * (1 + 0.4 * t) * (1 - pan * pan) }
                let blue: Color = on ? calm : .soft, line: Color = far && on ? .asked : blue
                if e > 0.02 {
                    var p = Path()
                    for i in 0...24 { let pan = -1 + Double(i) / 12; let pt = CGPoint(x: cx + pan * hw(0), y: yAt(front + 7, pan, 0)); i == 0 ? p.move(to: pt) : p.addLine(to: pt) }
                    for i in 0...24 { let pan = 1 - Double(i) / 12; p.addLine(to: CGPoint(x: cx + pan * hw(1), y: yAt(back, pan, 1))) }
                    p.closeSubpath()
                    ctx.fill(p, with: .linearGradient(Gradient(colors: [blue.opacity(0.06 * e), blue.opacity(0.28 * e)]), startPoint: CGPoint(x: 0, y: back - bow), endPoint: CGPoint(x: 0, y: front)))
                    ctx.stroke(p, with: .linearGradient(Gradient(colors: [.white.opacity(0.7 * e), blue.opacity(0.3 * e)]), startPoint: CGPoint(x: 0, y: back - bow), endPoint: CGPoint(x: 0, y: front)), lineWidth: 1)
                }
                let sx = half * (1 - m) * (0.3 + 0.7 * e), sp = sx / max(1, hw(0))
                for side in [-1.0, 1] {
                    let x = cx + side * sx, y = yAt(front, sp, 0) + (1 - e) * 14
                    let box = Path(roundedRect: CGRect(x: x - sq / 2, y: y - sq / 2, width: sq, height: sq), cornerRadius: 6, style: .continuous)
                    ctx.fill(box, with: .color(line.opacity(0.25)))
                    ctx.stroke(box, with: .linearGradient(Gradient(colors: [.white.opacity(0.8), line]), startPoint: CGPoint(x: x, y: y - sq / 2), endPoint: CGPoint(x: x, y: y + sq / 2)), lineWidth: 1.2)
                    if side > 0 && !mono {
                        ctx.draw(Text("\(Int(angle.rounded()))°").font(.system(size: 10)).foregroundColor(.soft), at: x > 265 ? CGPoint(x: x, y: y + sq / 2 + 3) : CGPoint(x: x + sq / 2 + 4, y: y), anchor: x > 265 ? .top : .leading)
                    }
                }
                for (i, dot) in Self.dots.enumerated() {
                    let (pan, dd) = dot, p = pan * 0.92
                    let xo = cx + p * hw(dd), yo = yAt(front - 2 - dd * (depth - 8), p, dd), xi = cx + pan * 20, yi = front + 16 - dd * 6
                    let rr = (3 + Double(i % 3)) * (0.6 + 0.4 * e), x = xi + (xo - xi) * e, y = yi + (yo - yi) * e
                    ctx.fill(Path(ellipseIn: CGRect(x: x - rr, y: y - rr, width: 2 * rr, height: 2 * rr)),
                             with: .radialGradient(Gradient(colors: [.white.opacity(0.75), blue.opacity(0.5 + Double(i % 4) * 0.12)]), center: CGPoint(x: x - rr * 0.35, y: y - rr * 0.4), startRadius: 0, endRadius: rr * 1.1))
                }
            }
        }
        .aspectRatio(300.0 / 172, contentMode: .fit).accessibilityHidden(true)
    }
}

/// What reaches the other side through a resistor between left and right, and below it the level against the resistor for this source.
private struct ResistorDrawing: View {
    let res: Double, src: Double, below: Double, on: Bool, calm: Color
    private var tone: Color { on ? calm : .soft }
    private static let x0 = 26.0, x1 = 296.0, y0 = 6.0, y1 = 78.0   // the curve's place: 1 Ω to 1 MΩ, 0 to -140 dB
    private static func x(_ v: Double) -> Double { x0 + v / 6 * (x1 - x0) }
    private static func y(_ d: Double) -> Double { y0 + min(1, -d / 140) * (y1 - y0) }

    var body: some View {
        let level = Readout(icon: "arrow.left.arrow.right", name: "Into the other side", value: below < 0.05 ? "0 dB" : "\u{2212}\(Int(below.rounded())) dB", color: on ? .ink : .soft).fixedSize()
        let wires = circuit.aspectRatio(165.0 / 66, contentMode: .fit).frame(minWidth: 150, idealWidth: 180, maxWidth: 230)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { level; Spacer(minLength: 0); wires }
            VStack(alignment: .leading, spacing: 8) { level; wires }
        }.modifier(Well()).accessibilityElement(children: .contain).accessibilityLabel("Resistor crossfeed: \(ohms[Int(res)] ?? "") from a \(ohms[Int(src)] ?? "") source")
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 3).fill(tone.opacity(0.35)).frame(width: 14, height: 8)
                Text("Crossfeed range").foregroundStyle(Color.soft)
                Spacer()
                Text(below <= 12 ? "In range" : "Below the range").fontWeight(.semibold).foregroundStyle(on ? Color.ink : .soft)
            }.font(.system(size: 11)).lineLimit(1).accessibilityElement(children: .combine)
            curve.aspectRatio(300.0 / 94, contentMode: .fit).overlay {
                GeometryReader { geo in
                    let k = geo.size.width / 300
                    Circle().fill(tone).frame(width: 8, height: 8).frame(width: 20, height: 20).modifier(Glassed(shape: Circle())).position(x: Self.x(res) * k, y: Self.y(-below) * k)
                }
            }.accessibilityHidden(true)
        }.modifier(Well())
    }

    private var circuit: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 165, y: size.width / 165)
            let y1 = 21.0, y2 = 53.0, xl = 14.0, xr = 162.0, rx = 96.0
            func text(_ t: String, _ x: Double, _ y: Double, size: CGFloat = 10, color: Color = .soft, anchor: UnitPoint) { ctx.draw(Text(t).font(.system(size: size)).foregroundColor(color), at: CGPoint(x: x, y: y), anchor: anchor) }
            text("L", xl - 5, y1, anchor: .trailing); text("R", xl - 5, y2, anchor: .trailing)
            for y in [y1, y2] {
                var wire = Path(); wire.move(to: CGPoint(x: xl + 22, y: y)); wire.addLine(to: CGPoint(x: xr, y: y))
                ctx.stroke(wire, with: .color(.ink.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                let box = Path(roundedRect: CGRect(x: xl, y: y - 5, width: 22, height: 10), cornerRadius: 5)   // the source, lit as the stage's speakers are
                ctx.fill(box, with: .color(tone.opacity(0.25)))
                ctx.stroke(box, with: .linearGradient(Gradient(colors: [.white.opacity(0.8), tone]), startPoint: CGPoint(x: xl, y: y - 5), endPoint: CGPoint(x: xl, y: y + 5)), lineWidth: 1.2)
            }
            text(ohms[Int(src)] ?? "", xl + 11, y1 - 12, size: 8, anchor: .center)
            var zig = Path(); zig.move(to: CGPoint(x: rx, y: y1)); zig.addLine(to: CGPoint(x: rx, y: y1 + 6))
            for i in 0..<6 { zig.addLine(to: CGPoint(x: rx + (i % 2 == 1 ? -5 : 5), y: y1 + 9 + Double(i) * 3.3)) }
            zig.addLine(to: CGPoint(x: rx, y: y2 - 6)); zig.addLine(to: CGPoint(x: rx, y: y2))
            ctx.stroke(zig, with: .color(tone), lineWidth: max(0.6, 3 - res * 0.4))
            text(ohms[Int(res)] ?? "", rx + 10, (y1 + y2) / 2, color: tone, anchor: .leading)
            for y in [y1, y2] { ctx.fill(Path(ellipseIn: CGRect(x: rx - 2.5, y: y - 2.5, width: 5, height: 5)), with: .color(tone)) }
            var arrow = Path()
            arrow.move(to: CGPoint(x: rx - 14, y: y1 + 4)); arrow.addQuadCurve(to: CGPoint(x: rx - 14, y: y2 - 4), control: CGPoint(x: rx - 22, y: (y1 + y2) / 2))
            arrow.move(to: CGPoint(x: rx - 18, y: y2 - 9)); arrow.addLine(to: CGPoint(x: rx - 14, y: y2 - 4)); arrow.addLine(to: CGPoint(x: rx - 10, y: y2 - 9))
            ctx.stroke(arrow, with: .color(tone.opacity(max(0.08, pow(10, -below / 40)))), lineWidth: 1.5)
        }.accessibilityHidden(true)
    }

    private var curve: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: size.width / 300, y: size.width / 300)
            func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ c: Color, _ w: CGFloat) {
                var p = Path(); p.move(to: CGPoint(x: x1, y: y1)); p.addLine(to: CGPoint(x: x2, y: y2)); ctx.stroke(p, with: .color(c), lineWidth: w)
            }
            func text(_ t: String, _ x: Double, _ y: Double, _ anchor: UnitPoint) { ctx.draw(Text(t).font(.system(size: 8.5)).foregroundColor(.soft), at: CGPoint(x: x, y: y), anchor: anchor) }
            for d in [0.0, -40, -80, -120] {
                line(Self.x0, Self.y(d), Self.x1, Self.y(d), .groove, 0.7)
                text(d == 0 ? "0" : "\u{2212}\(Int(-d))", Self.x0 - 4, Self.y(d), .trailing)
            }
            for v in [0, 2, 4, 6] { text(ohms[v] ?? "", Self.x(Double(v)), Self.y1 + 10, v == 6 ? .trailing : .center) }
            ctx.fill(Path(roundedRect: CGRect(x: Self.x0, y: Self.y(0), width: Self.x1 - Self.x0, height: Self.y(-12) - Self.y(0)), cornerRadius: 3), with: .color(tone.opacity(0.35)))
            var c = Path(), under = Path(); under.move(to: CGPoint(x: Self.x0, y: Self.y1))
            for i in 0...60 {
                let pt = CGPoint(x: Self.x(Double(i) / 10), y: Self.y(-20 * log10(1 + pow(10, Double(i) / 10 - src))))
                i == 0 ? c.move(to: pt) : c.addLine(to: pt); under.addLine(to: pt)
            }
            under.addLine(to: CGPoint(x: Self.x1, y: Self.y1)); under.closeSubpath()
            ctx.fill(under, with: .linearGradient(Gradient(colors: [tone.opacity(0.22), tone.opacity(0.02)]), startPoint: CGPoint(x: 0, y: Self.y0), endPoint: CGPoint(x: 0, y: Self.y1)))
            ctx.stroke(c, with: .color(tone), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            line(Self.x(res), Self.y(-below), Self.x(res), Self.y1, tone.opacity(0.5), 1)
        }
    }
}
