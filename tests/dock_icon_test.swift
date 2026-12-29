// mac/App/DockIcon.swift: the Dock icon glows in its middle while DSP is on, and is the normal icon when it is off. make -C mac test-app
// SPDX-License-Identifier: MIT
import AppKit

@main struct Test {
    static func main() {
        _ = NSApplication.shared
        var bad = 0
        func ck(_ what: String, _ ok: Bool) { print(ok ? "ok  " : "FAIL", what); if !ok { bad += 1 } }

        let base = NSImage(size: NSSize(width: 64, height: 64), flipped: false) { r in
            NSColor(srgbRed: 0.16, green: 0.14, blue: 0.41, alpha: 1).setFill()
            r.fill()
            return true
        }
        func sample(_ img: NSImage, _ x: Int, _ y: Int) -> (CGFloat, CGFloat, CGFloat) {
            let w = 64, h = 64
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
            img.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
            NSGraphicsContext.restoreGraphicsState()
            let c = rep.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
            return (c.redComponent, c.greenComponent, c.blueComponent)
        }
        func same(_ a: (CGFloat, CGFloat, CGFloat), _ b: (CGFloat, CGFloat, CGFloat)) -> Bool {
            abs(a.0 - b.0) < 0.02 && abs(a.1 - b.1) < 0.02 && abs(a.2 - b.2) < 0.02
        }

        ck("the glow is DSP's orange, #ff6b57", abs(DockIcon.glow.redComponent - 1) < 0.001 && abs(DockIcon.glow.greenComponent - 0.420) < 0.001 && abs(DockIcon.glow.blueComponent - 0.341) < 0.001)

        let off = DockIcon.image(base, on: false)
        ck("off, the icon is the one it was", off === base)
        ck("off, the middle is still the icon's own colour", same(sample(off, 32, 32), (0.16, 0.14, 0.41)))

        let on = DockIcon.image(base, on: true)
        let mid = sample(on, 32, 32), corner = sample(on, 2, 2), was = sample(base, 32, 32)
        ck("on, the middle is more orange than the icon was", mid.0 > was.0 + 0.08 && mid.0 > mid.2)
        ck("on, a corner stays the icon's own colour", same(corner, sample(base, 2, 2)))

        let start = NSApp.applicationIconImage!
        let startMid = sample(start, 32, 32)
        DockIcon.show(on: false)
        ck("off at the start, the Dock image is left as it was", same(sample(NSApp.applicationIconImage!, 32, 32), startMid))
        DockIcon.show(on: true)
        ck("on, the Dock image is the glowing one", sample(NSApp.applicationIconImage!, 32, 32).0 > startMid.0 + 0.08)
        DockIcon.show(on: true)
        ck("on again, the Dock image is still the glowing one", sample(NSApp.applicationIconImage!, 32, 32).0 > startMid.0 + 0.08)
        DockIcon.show(on: false)
        ck("off again, the Dock image is the normal icon", same(sample(NSApp.applicationIconImage!, 32, 32), startMid))

        if bad > 0 { exit(1) }
    }
}
