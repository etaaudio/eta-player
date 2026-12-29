// The Dock icon: a soft orange glow in its middle while DSP is on. SPDX-License-Identifier: MIT
import AppKit

enum DockIcon {
    /// BAE's --tube-glow, #ff6b57, the same orange as DSP in the bar.
    static let glow = NSColor(srgbRed: 1.000, green: 0.420, blue: 0.341, alpha: 1)
    private static var glowing = false

    /// The icon as it is, or with the glow. Off returns `base` itself.
    static func image(_ base: NSImage, on: Bool) -> NSImage {
        guard on else { return base }
        let size = base.size.width > 0 && base.size.height > 0 ? base.size : NSSize(width: 128, height: 128)
        return NSImage(size: size, flipped: false) { rect in
            base.draw(in: rect)
            guard let ctx = NSGraphicsContext.current?.cgContext else { return true }
            ctx.saveGState()
            ctx.setBlendMode(.sourceAtop)   // only where the icon is, not in the corners
            let mid = CGPoint(x: rect.midX, y: rect.midY)
            let colors = [glow.withAlphaComponent(0.42).cgColor, glow.withAlphaComponent(0).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                ctx.drawRadialGradient(g, startCenter: mid, startRadius: 0, endCenter: mid, endRadius: min(rect.width, rect.height) * 0.30, options: [])
            }
            ctx.restoreGState()
            return true
        }
    }

    /// The Dock shows the glow, or the bundle icon. The menu bar item keeps its own image.
    static func show(on: Bool) {
        if on == glowing { return }
        if on {
            guard let base = copy(NSApp.applicationIconImage) else { return }
            NSApp.applicationIconImage = image(base, on: true)
        } else {
            NSApp.applicationIconImage = nil   // the bundle icon, including its appearance
        }
        glowing = on
        NSApp.dockTile.display()
    }

    /// Pixels of its own, taken now: the Dock's image is one object that later assignments replace in place.
    private static func copy(_ image: NSImage?) -> NSImage? {
        guard let image, let tiff = image.tiffRepresentation, let kept = NSImage(data: tiff) else { return image }
        kept.size = image.size
        return kept
    }
}
