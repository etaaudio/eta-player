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

        let off = MenuMark.image(on: false)
        ck("off, the mark is a template", off.isTemplate)
        var offOrange = 0
        for y in 0..<36 { for x in 0..<36 { if orange(sample(off, x, y)) { offOrange += 1 } } }
        ck("off, the mark has no orange", offOrange == 0)

        let on = MenuMark.image(on: true)
        ck("on, the mark keeps its own colour", !on.isTemplate)
        var wave = 0, pentagon = 0
        for y in 14..<23 { for x in 4..<32 { if orange(sample(on, x, y)) { wave += 1 } } }
        for y in 2..<10 { for x in 14..<22 { let c = sample(on, x, y); if c.3 > 0.4 && !orange(c) { pentagon += 1 } } }
        ck("on, the sine wave is orange", wave > 8)
        ck("on, the pentagon is not orange", pentagon > 4)

        if bad > 0 { exit(1) }
    }
}
