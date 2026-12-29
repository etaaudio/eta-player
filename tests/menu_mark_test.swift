// mac/App/MenuMark.swift: while DSP is on, only the sine wave of the menu bar mark glows orange. make -C mac test-app
// SPDX-License-Identifier: MIT
import AppKit

@main struct Test {
    static func main() {
        _ = NSApplication.shared
        var bad = 0
        func ck(_ what: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", what); if !ok { bad += 1 } }

        func sample(_ img: NSImage, _ x: Int, _ y: Int) -> (CGFloat, CGFloat, CGFloat, CGFloat) {
            let n = 36
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            NSColor.clear.setFill()
            NSRect(x: 0, y: 0, width: n, height: n).fill()
            img.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
            NSGraphicsContext.restoreGraphicsState()
            let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
            return (c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent)
        }
        func orange(_ c: (CGFloat, CGFloat, CGFloat, CGFloat)) -> Bool { c.3 > 0.2 && c.0 > 0.7 && c.0 > c.2 + 0.2 && c.1 < 0.7 }

        ck("the glow is DSP's orange, #ff6b57", abs(MenuMark.glow.redComponent - 1) < 0.001 && abs(MenuMark.glow.greenComponent - 0.420) < 0.001 && abs(MenuMark.glow.blueComponent - 0.341) < 0.001)

        let off = MenuMark.off
        ck("off, the mark is a template", off.isTemplate)
        var offOrange = 0
        for y in 0..<36 { for x in 0..<36 { if orange(sample(off, x, y)) { offOrange += 1 } } }
        ck("off, the mark has no orange", offOrange == 0)

        ck("on, the pentagon stays a template", MenuMark.pentagon.isTemplate)
        var pentagonOrange = 0, pentagonInk = 0
        for y in 0..<36 { for x in 0..<36 {
            let c = sample(MenuMark.pentagon, x, y)
            if orange(c) { pentagonOrange += 1 }
            if y < 10 && c.3 > 0.4 { pentagonInk += 1 }
        } }
        ck("on, the pentagon has no orange", pentagonOrange == 0)
        ck("on, the pentagon is still drawn", pentagonInk > 4)

        ck("on, the wave keeps its own colour", !MenuMark.wave.isTemplate)
        var wave = 0, wavePentagon = 0
        for y in 14..<23 { for x in 4..<32 { if orange(sample(MenuMark.wave, x, y)) { wave += 1 } } }
        for y in 2..<10 { for x in 14..<22 { if sample(MenuMark.wave, x, y).3 > 0.4 { wavePentagon += 1 } } }
        ck("on, the sine wave is orange", wave > 8)
        ck("on, the wave image has no pentagon", wavePentagon == 0)

        if bad > 0 { exit(1) }
    }
}
