// Where the music goes: an ETA receiver, or one of this Mac's own outputs. SPDX-License-Identifier: MIT
import SwiftUI

/// The row at the panel's foot, with the menu of what there is.
struct PlayTo: View {
    @ObservedObject var p: Player
    @State private var all: [Here.Device] = []

    var body: some View {
        HStack(spacing: 10) {
            Tile(icon: "hifispeaker")
            Text("Play To")
            Spacer(minLength: 8)
            Menu {
                choice("ETA receiver", on: p.here == nil) { p.playTo(nil) }
                Divider()
                ForEach(all) { d in choice(d.name, on: p.here?.id == d.id) { p.playTo(d) } }
            } label: { Value(text: p.here?.name ?? "ETA receiver") }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
        }
        .padding(.horizontal, 16).frame(height: 48).overlay(alignment: .top) { Divider() }
        .task { while !Task.isCancelled { let now = await Task.detached { Here.all() }.value; if now != all { all = now }; try? await Task.sleep(for: .seconds(2)) } }   // one is plugged in
    }

    func choice(_ name: String, on: Bool, _ pick: @escaping () -> Void) -> some View { Toggle(name, isOn: Binding(get: { on }, set: { _ in if !on { pick() } })) }
}

/// In place of the receiver's settings.
struct HereCard: View {
    @ObservedObject var p: Player
    @AppStorage("convert") private var convert = true
    @AppStorage("volume") private var volume = 100.0
    @State private var rate = 0
    @State private var rates: [Int] = []
    @State private var feed = Feed()
    @AppStorage("precise") private var precise = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(p.here?.name ?? "", systemImage: "hifispeaker.fill").font(.headline).lineLimit(2).padding(.trailing, 40)   // clear of the ✕
            Text("The music goes straight to this device, past macOS's mixer. Turn your amplifier down before you press play: it may be much louder than other sound.")
            Toggle(isOn: Binding(get: { convert }, set: { on in convert = on; Task.detached { Here.shared.convert(on) } })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Convert and Dither")
                    Text("Songs this device can't play get a sample rate and bit depth it has. All others play as they are at 100 % volume.").font(.caption).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.toggleStyle(.switch).controlSize(.small)
            if convert {
                let dsd = p.player?["dop"] as? Bool == true
                HStack(spacing: 8) {
                    Image(systemName: volume < 0.5 ? "speaker.slash.fill" : "speaker.wave.2.fill").foregroundStyle(.secondary).frame(width: 22)
                    Slider(value: Binding(get: { volume }, set: { volume = $0.rounded(); Task.detached { Here.shared.setVolume() } }), in: 0...100).controlSize(.small).accessibilityLabel("Volume")
                    Text("\(Int(volume)) %").monospacedDigit().foregroundStyle(.secondary).frame(width: 46, alignment: .trailing)
                }.disabled(dsd).help(dsd ? "DSD can't be turned down" : "Below 100 % the music is dithered")
            }
            HStack {
                Text("Sample Rate")
                Spacer(minLength: 8)
                Picker("Sample Rate", selection: Binding(get: { made ? rate : 0 }, set: { r in rate = r; if r > 0 { converts() }; Task.detached { Here.shared.rate(r) } })) {
                    Text("Automatic").tag(0)
                    ForEach(rates, id: \.self) { Text("\(String(format: "%g", Double($0) / 1000)) kHz").tag($0) }
                    if !Here.dsd(rates).isEmpty { Divider(); ForEach(Here.dsd(rates), id: \.self) { Text("DSD\($0) (DoP)").tag($0) } }
                }.labelsHidden().fixedSize()
            }.help("Automatic: each song's own, if this device has it. No sound with some songs? Try 48 kHz. DSD is for a DAC that knows DoP; it is quieter than PCM on many.")
            if made, Here.dsd(rates).contains(rate) {
                HStack {
                    Text("DSD Modulator")
                    Spacer(minLength: 8)
                    Picker("DSD Modulator", selection: Binding(get: { precise }, set: { on in precise = on; Task.detached { Here.shared.precise(on) } })) { Text("Standard").tag(false); Text("Precision").tag(true) }.labelsHidden().fixedSize()
                }.help("Standard: 5th order. Precision: 7th order, with less noise near 20 kHz")
            }
            if let id = p.here?.id {
                CrossfeedRow(feed: Binding(get: { var f = feed; f.on = f.on && convert; return f }, set: { f in
                    feed = f; f.keep(id)
                    if f.on { converts() }
                    Task.detached { Here.shared.crossfeed() }
                }))
            }
            if p.hereVolume >= 0, p.hereVolume < 0.995, p.player?["bit_perfect"] as? Bool == true { Label("This device's own volume is at \(Int((p.hereVolume * 100).rounded())) %. For bit-perfect sound it has to be at 100 %.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            if p.player?["dop"] as? Bool == true || p.player?["to_dsd"] as? Int ?? 0 > 0 { Label("DSD goes as DoP. If you hear only faint noise, this device doesn't know DoP.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
            Text("Other programs have no sound on it until the music has stopped for 5 seconds. It stops when you quit ETA Player.").foregroundStyle(.secondary)
        }
        .font(.callout).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).padding(16)
        .task(id: p.here?.id) { while let id = p.here?.id, !Task.isCancelled { let has = await Task.detached { (Here.rates(id), Here.rate(id)) }.value; (rates, rate) = has; feed = Feed.of(id); try? await Task.sleep(for: .seconds(2)) } }   // it may be plugged in later
    }
}

extension HereCard {
    /// DSD, like crossfeed, needs Convert and Dither; a plain rate without it says what plays.
    private var made: Bool { convert || rate > 1000 }
    private func converts() { if !convert { convert = true; Task.detached { Here.shared.convert(true) } } }
}

/// In the bar, in place of the way to the receiver.
struct HerePill: View {
    let name: String
    var body: some View { Label(name, systemImage: "hifispeaker.fill").labelStyle(.titleAndIcon).lineLimit(1).truncationMode(.tail).frame(maxWidth: 128).padding(.horizontal, 6).contentShape(Rectangle()) }
}
