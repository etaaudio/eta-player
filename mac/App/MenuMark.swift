// The menu bar mark. While DSP is on, only its sine wave glows orange. SPDX-License-Identifier: MIT
import AppKit
import SwiftUI

enum MenuMark {
    /// BAE's --tube-glow, #ff6b57, the same orange as DSP in the bar.
    static let glow = NSColor(srgbRed: 1.000, green: 0.420, blue: 0.341, alpha: 1)

    /// The pentagon with the wave across it. Off, a template macOS colours for the menu bar. On, the wave is orange and the pentagon stays the menu bar's colour.
    static func image(on: Bool) -> NSImage {
        let i = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let shape = Path { p in
                p.addLines((0..<5).map { n in let a = CGFloat(n) * 2 * .pi / 5 - .pi / 2; return CGPoint(x: 9 + 7 * cos(a), y: 9.4 + 7 * sin(a)) })
                p.closeSubpath()
            }
            let wave = Path { p in
                let r = CGRect(x: 1.2, y: 7.6, width: 15.6, height: 4.4)
                for i in 0...32 {
                    let t = CGFloat(i) / 32, at = CGPoint(x: r.minX + r.width * t, y: r.midY - r.height / 2 * sin(2 * .pi * t))
                    if i == 0 { p.move(to: at) } else { p.addLine(to: at) }
                }
            }
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let dark = NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            (on ? (dark ? NSColor.white : NSColor.black) : NSColor.black).setStroke()
            c.setLineCap(.round); c.setLineJoin(.round)
            c.addPath(shape.cgPath); c.setLineWidth(1.3); c.strokePath()
            c.setBlendMode(.clear); c.addPath(wave.cgPath); c.setLineWidth(4); c.strokePath()
            c.setBlendMode(.normal)
            if on {
                c.setShadow(offset: .zero, blur: 2.5, color: glow.cgColor)
                glow.setStroke()
            }
            c.addPath(wave.cgPath); c.setLineWidth(1.6); c.strokePath()
            return true
        }
        i.isTemplate = !on
        return i
    }
}
