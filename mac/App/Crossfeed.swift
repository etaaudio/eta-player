// Crossfeed for headphones: its switch, and the window that grows out of it with BAE's stage. The drawings are from BAE Sender (app/BAEPlayer.swift); that copy leads.
// SPDX-License-Identifier: MPL-2.0
import SwiftUI

private extension Color { static let calm = Color.accentColor, ink = Color.primary, soft = Color.secondary, asked = Color.orange, groove = Color.primary.opacity(0.15), card = Color(nsColor: .controlBackgroundColor) }
private let ohms: [Int: String] = [-1: "0.1 Ω", 0: "1 Ω", 1: "10 Ω", 2: "100 Ω", 3: "1 kΩ", 4: "10 kΩ", 5: "100 kΩ", 6: "1 MΩ"]

/// The crossfeed of what plays the music, a receiver or an output of this Mac: for its button, its row in the receiver's place and the window over the player.
@MainActor final class Crossfeed: ObservableObject {
    static let shared = Crossfeed()
    @Published private var feed = Feed()
    @Published private var asked: Bool?   // of a receiver, until ETA's service says the same
    @Published private var askedModes: Bool?   // the switch in the bar, as long
    @Published var open = false
    private var id = ""
    private var last: Task<Void, Never>?
    var from = CGPoint.zero   // the middle of its button, in the receiver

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

    /// The switch in the bar: whether any of crossfeed, dither and the DSD modes is on. Without it ETA changes only what the device can't play.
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

/// One switch in the bar, as in Lyte: macOS's own glass while it is off, Lyte's green while it is on.
struct ModesSwitch: View {
    @ObservedObject var p: Player
    @ObservedObject private var c = Crossfeed.shared
    @AppStorage("convert") private var convert = true   // drawn again when it changes

    var body: some View {
        let on = c.modes(p)
        Toggle("Sound Modes", isOn: Binding(get: { on }, set: { c.setModes(p, $0) })).labelsHidden().toggleStyle(.switch).controlSize(.small).tint(Color(red: 0.125, green: 0.702, blue: 0.49)).padding(.horizontal, 6)
            .disabled(p.here == nil && !(p.status["crossfeed"] is String))
            .help(on ? "Sound modes are on: crossfeed, dither and your DSD mode" : "Sound modes are off: ETA changes only what your DAC can't play. Turn on for crossfeed, dither and your DSD mode")
    }
}

/// In the bar, whatever plays the music: a click turns it on or off, the arrow has the rest.
struct CrossfeedButton: View {
    @ObservedObject var p: Player
    @ObservedObject private var c = Crossfeed.shared
    @AppStorage("convert") private var convert = true   // drawn again when it changes

    var body: some View {
        let feed = c.of(p), on = feed.wrappedValue.on
        Menu {
            ForEach(["light", "medium", "strong", "mono"], id: \.self) { m in
                Toggle(m.capitalized, isOn: Binding(get: { on && feed.wrappedValue.mode == m }, set: { _ in var f = feed.wrappedValue; f.pick(m); f.on = true; feed.wrappedValue = f }))
            }
            Divider()
            Button("Crossfeed Settings…") { c.open = true }
        } label: {
            Label("Crossfeed", systemImage: on ? "headphones.circle.fill" : "headphones")   // the bar draws a menu without its colour
        } primaryAction: { feed.wrappedValue.on.toggle() }
            .disabled(p.here == nil && !(p.status["crossfeed"] is String))
            .help("Crossfeed is \(on ? "on" : "off"). For headphones. DSD songs play without it").accessibilityValue(on ? "On" : "Off")
    }
}

struct CrossfeedRow: View {
    @Binding var feed: Feed
    @ObservedObject private var c = Crossfeed.shared

    var body: some View {
        HStack(spacing: 8) {
            Text("Crossfeed")
            Spacer(minLength: 8)
            Button { c.open.toggle() } label: {
                HStack(spacing: 5) { Text(feed.mode.capitalized); Image(systemName: "slider.horizontal.3") }.foregroundStyle(.secondary).padding(.vertical, 3).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Set crossfeed").accessibilityLabel("Set crossfeed: \(feed.mode)")
                .onGeometryChange(for: CGPoint.self) { let f = $0.frame(in: .global); return CGPoint(x: f.midX, y: f.midY) } action: { c.from = $0 }
            Toggle("Crossfeed", isOn: $feed.on).labelsHidden().toggleStyle(.switch).controlSize(.small)
        }.help("For headphones. Each ear also hears some of the other side, as it does with loudspeakers. DSD songs play without crossfeed")
    }
}

/// The window, in the middle of the main player. It grows out of its button; a click beside it, ✕ or Esc sends it back.
struct CrossfeedOver: View {
    @ObservedObject var p: Player
    let receiver: CGPoint?   // where the receiver begins, from the right end and the top; nil: it is closed, and the button is in the bar
    @ObservedObject private var c = Crossfeed.shared
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var size = CGSize(width: 440, height: 490)

    var body: some View {
        GeometryReader { g in
            let room = CGSize(width: g.size.width, height: max(g.size.height - 92, min(size.height + 16, g.size.height)))   // above the player, where that fits
            let button = receiver.map { CGPoint(x: g.size.width - $0.x + c.from.x, y: $0.y + c.from.y) } ?? CGPoint(x: g.size.width - 200, y: -20), corner = CGPoint(x: (room.width - size.width) / 2, y: (room.height - size.height) / 2)
            ZStack {
                if c.open {
                    Color.clear.contentShape(Rectangle()).onTapGesture { c.open = false }.accessibilityHidden(true)
                    CrossfeedWindow(feed: c.of(p), close: { c.open = false }).modifier(Glass())
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                        .contentShape(Rectangle()).onTapGesture {}
                        .transition(still ? .opacity : .scale(scale: 0.05, anchor: UnitPoint(x: (button.x - corner.x) / size.width, y: (button.y - corner.y) / size.height)).combined(with: .opacity))
                }
            }.frame(width: room.width, height: room.height).animation(.timingCurve(0.4, 0, 0.2, 1, duration: still ? 0.15 : 0.35), value: c.open)
        }
    }

    private struct Glass: ViewModifier {
        func body(content: Content) -> some View {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            if #available(macOS 26, *) { content.glassEffect(.regular, in: shape) } else { content.background(.regularMaterial, in: shape).overlay { shape.strokeBorder(.white.opacity(0.18)).allowsHitTesting(false) }.shadow(color: .black.opacity(0.3), radius: 14, y: 4) }
        }
    }
}

struct CrossfeedWindow: View {
    @Binding var feed: Feed
    var close: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Text("Crossfeed").font(.headline)
                Toggle("Crossfeed", isOn: $feed.on).labelsHidden().toggleStyle(.switch)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).frame(width: 28, height: 28).contentShape(Circle()) }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help("Close").accessibilityLabel("Close")
            }
            Picker("Crossfeed", selection: Binding(get: { feed.mode }, set: { feed.pick($0) })) { ForEach(Feed.modes, id: \.self) { Text($0.capitalized).tag($0) } }.pickerStyle(.segmented).labelsHidden()
            if feed.mode == "resistor" {
                ResistorDrawing(res: feed.res, src: feed.src, on: feed.on)
                knob("Resistor", $feed.res, 0...6, 1) { ohms[Int($0)] ?? "" }
                knob("Source", $feed.src, -1...3, 1) { ohms[Int($0)] ?? "" }
            } else {
                Stage(mode: feed.mode, db: feed.db, us: feed.us, hz: feed.hz, on: feed.on)
                if feed.mode != "mono" {
                    knob("Amount", own($feed.db), 1...15, 0.5) { "\u{2212}\($0.formatted()) dB" }
                    knob("Cutoff", own($feed.hz), 300...2000, 10) { "\(Int($0)) Hz" }
                    knob("Delay", own($feed.us), 100...700, 10) { "\(Int($0)) µs" }
                }
            }
        }.padding(20).frame(width: 440)
    }

    /// Moving a preset's slider makes it Custom.
    private func own(_ v: Binding<Double>) -> Binding<Double> { Binding(get: { v.wrappedValue }, set: { v.wrappedValue = $0; feed.mode = "custom" }) }
    private func knob(_ name: String, _ v: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double, _ text: (Double) -> String) -> some View {
        VStack(spacing: 4) {
            HStack { Text(name); Spacer(); Text(text(v.wrappedValue)).foregroundStyle(.secondary).monospacedDigit() }
            Slider(value: Binding(get: { v.wrappedValue }, set: { let n = ($0 / step).rounded() * step; if n != v.wrappedValue { v.wrappedValue = n } }), in: range)
                .tint(name == "Delay" && v.wrappedValue > 630 ? .orange : nil).accessibilityLabel(name).accessibilityValue(text(v.wrappedValue))
        }
    }
}

/// Where the sound sits. Delay sets the width (through a 630 µs head), amount
/// how far sound leaves the head, cutoff how deep the stage goes.
private struct Stage: View {
    let mode: String, db: Double, us: Double, hz: Double, on: Bool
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
                let blue: Color = on ? .calm : .soft, line: Color = far && on ? .asked : blue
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
    let res: Double, src: Double, on: Bool
    var body: some View {
        GeometryReader { geo in
            let k = geo.size.width / 300, r = res, o = src, db = -20 * log10(1 + pow(10, r - o))
            ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                ctx.scaleBy(x: k, y: k)
                let blue: Color = on ? .calm : .soft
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
            Circle().fill(on ? Color.calm : .soft).overlay { Circle().strokeBorder(.white.opacity(0.8)) }.frame(width: 9 * k, height: 9 * k).position(x: (26 + r / 6 * 270) * k, y: (104 + min(1, -db / 140) * 72) * k)   // X(r), Y(db)
            }
        }
        .aspectRatio(300.0 / 190.0, contentMode: .fit)
        .accessibilityLabel("Resistor crossfeed: \(ohms[Int(res)] ?? "") from a \(ohms[Int(src)] ?? "") source")
    }
}
