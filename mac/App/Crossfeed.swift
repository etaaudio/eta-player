// Crossfeed for headphones: the bar's lens, and the window below the bar with BAE's stage. The drawings are from BAE Sender (app/BAEPlayer.swift); that copy leads.
// SPDX-License-Identifier: MPL-2.0
import SwiftUI

private extension Color { static let ink = Color.primary, soft = Color.secondary, asked = Color.orange, groove = Color.primary.opacity(0.15), card = Color(nsColor: .controlBackgroundColor) }
private let ohms: [Int: String] = [-1: "0.1 Ω", 0: "1 Ω", 1: "10 Ω", 2: "100 Ω", 3: "1 kΩ", 4: "10 kΩ", 5: "100 kΩ", 6: "1 MΩ"]

/// The crossfeed of what plays the music, a receiver or an output of this Mac: for the lens in the bar and the window over the player.
@MainActor final class Crossfeed: ObservableObject {
    static let shared = Crossfeed()
    @Published private var feed = Feed()
    @Published private var asked: Bool?   // of a receiver, until ETA's service says the same
    @Published private var askedModes: Bool?   // the lens in the bar, as long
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

    /// The lens in the bar: whether any of crossfeed, dither and the DSD modes is on. Without it ETA changes only what the device can't play.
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

/// The sound modes in the bar, off or on: a lens of glass on a track, which glows in the colour of BAE's effects while they are on. Click it or drag it. Crossfeed's window opens from the More menu.
struct ModesLens: View {
    @ObservedObject var p: Player
    @ObservedObject private var c = Crossfeed.shared
    @AppStorage("convert") private var convert = true   // drawn again when it changes
    @GestureState private var pull: CGFloat?   // how far it is dragged; nil again by itself
    @Environment(\.accessibilityReduceMotion) private var still
    private let way: CGFloat = 30, lens: CGFloat = 36

    var body: some View {
        let on = c.modes(p), can = p.here != nil || p.status["crossfeed"] is String, from = on ? way : 0
        let glow = Color(red: 1.000, green: 0.420, blue: 0.341)   // BAE's --tube-glow, #ff6b57
        let x = min(max(from + (pull ?? 0), 0), way), lit = x / way, set = { (to: Bool) in if to != on { c.setModes(p, to) } }
        ZStack(alignment: .leading) {
            Capsule().fill(.primary.opacity(0.16)).frame(height: 22)
            Capsule().fill(glow).frame(height: 22).opacity(lit).shadow(color: glow.opacity(0.75 * lit), radius: 7)
            glass.frame(width: lens, height: 28).scaleEffect(pull == nil ? 1 : 1.1).offset(x: x)
        }
        .frame(width: way + lens, height: 36).contentShape(Rectangle()).background { Held() }
        .gesture(DragGesture(minimumDistance: 0).updating($pull) { v, m, _ in if m != nil || abs(v.translation.width) > 2 { m = v.translation.width } }
            .onEnded { v in set(abs(v.translation.width) > 2 ? from + v.translation.width > way / 2 : !on) })
        .animation(still ? nil : pull == nil ? .spring(duration: 0.3, bounce: 0.2) : .interactiveSpring, value: x)
        .padding(.horizontal, 6).disabled(!can).opacity(can ? 1 : 0.4)
        .help(on ? "Sound modes are on: crossfeed, dither and your DSD mode" : "Sound modes are off: ETA changes only what your DAC can't play. Turn on for crossfeed, dither and your DSD mode")
        .accessibilityRepresentation { Toggle("Sound Modes", isOn: Binding(get: { on }, set: set)).disabled(!can) }
    }

    @ViewBuilder private var glass: some View {
        let edge = Capsule().strokeBorder(.white.opacity(0.8), lineWidth: 1.2)
        if #available(macOS 26, *) { Color.clear.glassEffect(.clear.interactive(), in: .capsule).overlay { edge } } else { Capsule().fill(.white.opacity(0.2)).overlay { edge } }
    }
}

/// Dragging what is before it doesn't move the window.
private struct Held: NSViewRepresentable {
    final class V: NSView { override var mouseDownCanMoveWindow: Bool { false } }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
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
                CrossfeedWindow(feed: c.of(p), calm: tint, wide: wide, close: { c.open = false }).modifier(OnFloor(floor: floor, round: 22))
                    .contentShape(Rectangle()).onTapGesture {}
                    .padding(.trailing, end).padding(.top, 6).transition(.opacity)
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

struct CrossfeedWindow: View {
    @Binding var feed: Feed
    var calm = Color.accentColor, wide: CGFloat = 440
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Crossfeed").font(.headline).accessibilityAddTraits(.isHeader)
                .background { Button("Close", action: close).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
            ViewThatFits(in: .horizontal) { kinds(Feed.modes[...]); VStack(spacing: 6) { kinds(Feed.modes.prefix(3)); kinds(Feed.modes.suffix(3)) } }.modifier(Filling())
            if feed.mode == "resistor" {
                ResistorDrawing(res: feed.res, src: feed.src, on: feed.on, calm: calm)
                knob("Resistor", $feed.res, 0...6, 1) { ohms[Int($0)] ?? "" }
                knob("Source", $feed.src, -1...3, 1) { ohms[Int($0)] ?? "" }
            } else {
                Stage(mode: feed.mode, db: feed.db, us: feed.us, hz: feed.hz, on: feed.on, calm: calm)
                if feed.mode != "mono" {
                    knob("Amount", own($feed.db), 1...15, 0.5) { "\u{2212}\($0.formatted()) dB" }
                    knob("Cutoff", own($feed.hz), 300...2000, 10) { "\(Int($0)) Hz" }
                    knob("Delay", own($feed.us), 100...700, 10) { "\(Int($0)) µs" }
                }
            }
        }.padding(20).frame(width: wide).tint(calm).accessibilityAction(.escape, close)
    }

    /// Choosing one turns crossfeed on.
    private func kinds(_ some: ArraySlice<String>) -> some View {
        Picker("Crossfeed", selection: Binding<String?>(get: { some.contains(feed.mode) ? feed.mode : nil }, set: { m in if let m { var f = feed; f.pick(m); f.on = true; feed = f } })) { ForEach(some, id: \.self) { Text($0.capitalized).tag(Optional($0)) } }.pickerStyle(.segmented).labelsHidden()
    }

    /// Moving a preset's slider makes it Custom.
    private func own(_ v: Binding<Double>) -> Binding<Double> { Binding(get: { v.wrappedValue }, set: { v.wrappedValue = $0; feed.mode = "custom" }) }
    private func knob(_ name: String, _ v: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ text: (Double) -> String) -> some View {
        VStack(spacing: 4) {
            HStack { Text(name); Spacer(); Text(text(v.wrappedValue)).foregroundStyle(.secondary).monospacedDigit() }
            Slider(value: Binding(get: { v.wrappedValue }, set: { let n = ($0 / step).rounded() * step; if n != v.wrappedValue { v.wrappedValue = n } }), in: range)
                .tint(name == "Delay" && v.wrappedValue > 630 ? .orange : calm).accessibilityLabel(name).accessibilityValue(text(v.wrappedValue))
        }
    }
}

/// A row of choices as wide as its place, where macOS can.
private struct Filling: ViewModifier {
    func body(content: Content) -> some View { if #available(macOS 26, *) { content.buttonSizing(.flexible) } else { content } }
}

/// Where the sound sits. Delay sets the width (through a 630 µs head), amount
/// how far sound leaves the head, cutoff how deep the stage goes.
private struct Stage: View {
    let mode: String, db: Double, us: Double, hz: Double, on: Bool, calm: Color
    static let dots: [(Double, Double)] = [(-0.95, 0.15), (-0.6, 0.55), (-0.3, 0.95), (0, 0.3), (0.05, 0.75), (0.35, 1), (0.65, 0.45), (0.9, 0.1),
        (-0.15, 0.05), (0.5, 0.8), (-0.8, 0.85), (0.2, 0.5), (-0.45, 0.25), (0.8, 0.7), (-0.05, 0.55)]

    var body: some View {
        GeometryReader { geo in
            let k = geo.size.width / 300
            Canvas { ctx, _ in
                ctx.scaleBy(x: k, y: k)
                let mono = mode == "mono", d = mono ? 0 : db
                let kk = min(1, pow(10, -d / 20) / 0.6), e = pow(kk, 0.7), m = mono ? 1.0 : 0
                let angle = asin(min(1, us / 630)) * 180 / .pi
                let dull = min(1, 700 / hz), far = !mono && us > 630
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
                let width = e < 0.05 ? "Between your ears" : mono ? "Centre" : "±\(Int(angle.rounded()))°"
                let stage = !on ? "off" : e < 0.05 ? "inside your head" : mono ? "one source, full depth" : e < 0.6 ? "opening up" : "wide and deep"
                ctx.draw(Text("Width").font(.system(size: 10)).foregroundColor(.soft), at: CGPoint(x: 0, y: 5), anchor: .leading)
                ctx.draw(Text(width).font(.system(size: 13, weight: .semibold)).foregroundColor(far && on ? .asked : on ? .ink : .soft), at: CGPoint(x: 0, y: 20), anchor: .leading)
                ctx.draw(Text("Stage").font(.system(size: 10)).foregroundColor(.soft), at: CGPoint(x: 300, y: 5), anchor: .trailing)
                ctx.draw(Text(stage).font(.system(size: 13, weight: .semibold)).foregroundColor(on ? .ink : .soft), at: CGPoint(x: 300, y: 20), anchor: .trailing)
            }
        }
        .aspectRatio(300.0 / 172, contentMode: .fit)
        .accessibilityElement().accessibilityLabel("Where the sound sits")
    }
}

/// What reaches the other side through a resistor between left and right, and the level against the resistor for this source.
private struct ResistorDrawing: View {
    let res: Double, src: Double, on: Bool, calm: Color
    var body: some View {
        GeometryReader { geo in
            let k = geo.size.width / 300, r = res, o = src, db = -20 * log10(1 + pow(10, r - o))
            ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                ctx.scaleBy(x: k, y: k)
                let blue: Color = on ? calm : .soft
                func text(_ t: String, _ x: Double, _ y: Double, size: CGFloat = 10, color: Color = .soft, weight: Font.Weight = .regular, anchor: UnitPoint = .leading) {
                    ctx.draw(Text(t).font(.system(size: size, weight: weight)).foregroundColor(color), at: CGPoint(x: x, y: y), anchor: anchor)
                }
                func line(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double, _ c: Color, _ w: CGFloat = 1, dash: [CGFloat] = [], opacity: Double = 1) {
                    var p = Path(); p.move(to: CGPoint(x: x1, y: y1)); p.addLine(to: CGPoint(x: x2, y: y2))
                    ctx.stroke(p, with: .color(c.opacity(opacity)), style: StrokeStyle(lineWidth: w, dash: dash))
                }
                text(db > -0.05 ? "0 dB" : "\u{2212}\(Int(abs(db).rounded())) dB", 0, 8, size: 13, color: on ? .ink : .soft, weight: .semibold)
                text("each channel into the other", 0, 22)
                let y1 = 46.0, y2 = 78.0, xl = 150.0, xr = 290.0, rx = 230.0
                text("L", xl - 6, y1, anchor: .trailing); text("R", xl - 6, y2, anchor: .trailing)
                for y in [y1, y2] {
                    line(xl, y, xr, y, .ink, 1.5, opacity: 0.6)
                    let box = Path(roundedRect: CGRect(x: xl, y: y - 5, width: 22, height: 10), cornerRadius: 5)
                    ctx.fill(box, with: .color(.card)); ctx.stroke(box, with: .color(.soft))
                }
                text(ohms[Int(o)] ?? "", xl + 11, y1 - 11, size: 8, anchor: .center)
                var zig = Path(); zig.move(to: CGPoint(x: rx, y: y1)); zig.addLine(to: CGPoint(x: rx, y: y1 + 6))
                for i in 0..<6 { zig.addLine(to: CGPoint(x: rx + (i % 2 == 1 ? -5 : 5), y: y1 + 9 + Double(i) * 3.3)) }
                zig.addLine(to: CGPoint(x: rx, y: y2 - 6)); zig.addLine(to: CGPoint(x: rx, y: y2))
                ctx.stroke(zig, with: .color(blue), lineWidth: max(0.6, 3 - r * 0.4))
                text(ohms[Int(r)] ?? "", rx + 10, (y1 + y2) / 2, color: blue)
                for y in [y1, y2] { ctx.fill(Path(ellipseIn: CGRect(x: rx - 2.5, y: y - 2.5, width: 5, height: 5)), with: .color(blue)) }
                var arrow = Path()
                arrow.move(to: CGPoint(x: rx - 14, y: y1 + 4)); arrow.addQuadCurve(to: CGPoint(x: rx - 14, y: y2 - 4), control: CGPoint(x: rx - 22, y: (y1 + y2) / 2))
                arrow.move(to: CGPoint(x: rx - 18, y: y2 - 9)); arrow.addLine(to: CGPoint(x: rx - 14, y: y2 - 4)); arrow.addLine(to: CGPoint(x: rx - 10, y: y2 - 9))
                ctx.stroke(arrow, with: .color(blue.opacity(max(0.08, pow(10, db / 40)))), lineWidth: 1.5)
                // Level against the resistor for this source: 1 Ω to 1 MΩ, 0 to -140 dB.
                let gx0 = 26.0, gx1 = 296.0, gy0 = 104.0, gy1 = 176.0
                let X = { (v: Double) in gx0 + v / 6 * (gx1 - gx0) }, Y = { (d: Double) in gy0 + min(1, -d / 140) * (gy1 - gy0) }
                ctx.fill(Path(roundedRect: CGRect(x: gx0, y: gy0, width: gx1 - gx0, height: gy1 - gy0), cornerRadius: 10, style: .continuous), with: .color(.groove.opacity(0.4)))
                for d in [0.0, -40, -80, -120] {
                    if d < 0 { line(gx0, Y(d), gx1, Y(d), .groove, 0.7, opacity: 0.6) }
                    text(d == 0 ? "0" : "\u{2212}\(Int(-d))", gx0 - 4, Y(d), size: 8, anchor: .trailing)
                }
                for v in [0, 2, 4, 6] { text(ohms[v] ?? "", X(Double(v)), gy1 + 9, size: 8, anchor: v == 6 ? .trailing : .center) }
                ctx.fill(Path(roundedRect: CGRect(x: gx0, y: Y(0), width: gx1 - gx0, height: Y(-12) - Y(0)), cornerRadius: 3), with: .color(blue.opacity(0.12)))
                text("crossfeed range", gx1 - 2, Y(-6), size: 8, color: blue, anchor: .trailing)
                var c = Path()
                for i in 0...60 {
                    let pt = CGPoint(x: X(Double(i) / 10), y: Y(-20 * log10(1 + pow(10, Double(i) / 10 - o))))
                    i == 0 ? c.move(to: pt) : c.addLine(to: pt)
                }
                ctx.stroke(c, with: .color(blue), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                line(X(r), gy0, X(r), gy1, blue, opacity: 0.35)
            }
            Circle().fill(on ? calm : .soft).overlay { Circle().strokeBorder(.white.opacity(0.8)) }.frame(width: 9 * k, height: 9 * k).position(x: (26 + r / 6 * 270) * k, y: (104 + min(1, -db / 140) * 72) * k)   // X(r), Y(db)
            }
        }
        .aspectRatio(300.0 / 190.0, contentMode: .fit)
        .accessibilityLabel("Resistor crossfeed: \(ohms[Int(res)] ?? "") from a \(ohms[Int(src)] ?? "") source")
    }
}
