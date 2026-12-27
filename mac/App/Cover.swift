// The covers of the songs, and the colours they give the window. SPDX-License-Identifier: MIT
import AVFoundation
import AppKit
import CryptoKit

/// Album covers, small: the one in the file, else a picture in the album's folder. Kept for the session, and the library's on this Mac: from a NAS each takes 20 times as long, and more while it wakes up.
enum Cover {
    static let kept: NSCache<NSURL, NSImage> = { let c = NSCache<NSURL, NSImage>(); c.countLimit = 500; return c }()
    private static let none = NSImage()   // looked, and there is none

    /// Files have other covers now: what is kept for the session is read again, and the views that show one are told. `album`: the address of the one that changed; nil: any may have.
    /// Until the library has seen it, an album has the address of its cover before, so from here on its samples are neither used nor made, until the next start.
    static func forget(_ album: URL? = nil) {
        if let f = album.flatMap(sample) { try? FileManager.default.removeItem(at: f) } else if album == nil { try? FileManager.default.removeItem(at: samples) }
        lock.withLock { if let album { stale?.insert(album.path) } else { stale = nil } }
        kept.removeAllObjects(); NotificationCenter.default.post(name: changed, object: nil)
    }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var stale: Set<String>? = []   // songs whose album has another cover since the start; nil: all
    static let changed = Notification.Name("ETACoverChanged")

    static func of(_ url: URL) async -> NSImage? {
        if let i = kept.object(forKey: url as NSURL) { return i === none ? nil : i }
        let i = await Task.detached(priority: .utility) {
            guard let f = sample(url) else { return await read(url) }
            if let i = small(CGImageSourceCreateWithURL(f as CFURL, nil), 160) { return i }
            let i = await read(url)
            if let c = i?.cgImage(forProposedRect: nil, context: nil, hints: nil), let d = NSBitmapImageRep(cgImage: c).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) {
                try? FileManager.default.createDirectory(at: samples, withIntermediateDirectories: true); try? d.write(to: f, options: .atomic)
            }
            return i
        }.value
        if let i { kept.setObject(i, forKey: url as NSURL) }
        else if await Task.detached(operation: { FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) }).value { kept.setObject(none, forKey: url as NSURL) }   // not while its drive is away
        return i
    }

    /// About 11 KB each. macOS empties this folder when the disk is full.
    // ponytail: the samples of covers that changed stay there; remove old ones if that ever adds up
    nonisolated(unsafe) static var samples = URL.cachesDirectory.appending(path: "ETA Player Covers")   // the tests have their own
    /// Only for an album in the library: its address ends with the cover's colour (Album.cover), so another cover has another sample.
    private static func sample(_ url: URL) -> URL? {
        url.fragment == nil || lock.withLock({ stale?.contains(url.path) ?? true }) ? nil : samples.appending(path: SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg")
    }

    /// For the top of the window: sharp, and not kept.
    static func large(_ url: URL, _ most: Int = 700) async -> NSImage? { await Task.detached(priority: .userInitiated) { await read(url, most) }.value }

    /// The colour the cover gives the window (CoverHue.swift).
    static func hue(_ url: URL) async -> Double? { await of(url)?.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap(CoverHue.of) }

    private static func read(_ url: URL, _ most: Int = 160) async -> NSImage? {
        if let d = SongTags(url, picture: true)?.picture, !SongTags.chosen(url), let i = small(CGImageSourceCreateWithData(d as CFData, nil), most) { return i }
        let tags = (try? await AVURLAsset(url: url).load(.metadata)) ?? []   // macOS knows some others
        if let art = AVMetadataItem.metadataItems(from: tags, filteredByIdentifier: .commonIdentifierArtwork).first, let d = try? await art.load(.dataValue), !SongTags.chosen(url),
           let i = small(CGImageSourceCreateWithData(d as CFData, nil), most) { return i }
        let dir = url.deletingLastPathComponent()
        for n in ["cover.jpg", "cover.png", "folder.jpg", "folder.png", "front.jpg"] {
            if let i = small(CGImageSourceCreateWithURL(dir.appendingPathComponent(n) as CFURL, nil), most) { return i }
        }
        return nil
    }

    static func small(_ s: CGImageSource?, _ most: Int) -> NSImage? {
        // Shrinking opens the whole picture: a small file with huge dimensions can need gigabytes
        guard let s, let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any],
              let w = p[kCGImagePropertyPixelWidth] as? Double, let h = p[kCGImagePropertyPixelHeight] as? Double, w * h <= 50e6,
              let i = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: most,
                                                                 kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary) else { return nil }
        return NSImage(cgImage: i, size: .zero)
    }
}
