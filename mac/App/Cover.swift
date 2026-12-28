// The covers of the songs, and the colours they give the window. SPDX-License-Identifier: MIT
import AVFoundation
import AppKit
import CryptoKit

/// Album covers, small: cover.jpg or cover.png in the album's folder, else the picture in the song, else another one in the folder. In a mix (SongTags.unsorted) a song has its own, and the album those of its songs together. Kept for the session, and the library's on this Mac: from a NAS each takes 20 times as long, and more while it wakes up.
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
        let i = await Task.detached(priority: .utility) { await here(url, sample(url), 160, 160, 0.8) { sample(url) } }.value
        if let i { kept.setObject(i, forKey: url as NSURL) }
        else if await Task.detached(operation: { FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) }).value { kept.setObject(none, forKey: url as NSURL) }   // not while its drive is away
        return i
    }

    /// The sample `f`, else the cover itself, which is kept as `f` with `side` pixels. `now`: what its sample is once it is read, another one if the cover changed meanwhile.
    private static func here(_ url: URL, _ f: URL?, _ side: Int, _ most: Int, _ quality: Double, _ now: () -> URL?) async -> NSImage? {
        guard let f else { return await read(url, most) }
        if let i = small(CGImageSourceCreateWithURL(f as CFURL, nil), most) { return i }
        let i = await read(url, side)
        guard let c = i?.cgImage(forProposedRect: nil, context: nil, hints: nil), let d = NSBitmapImageRep(cgImage: c).representation(using: .jpeg, properties: [.compressionFactor: quality]) else { return i }
        if now() == f {
            // The songs of an album have the same picture: one file with a name for each.
            let one = named(d); try? FileManager.default.createDirectory(at: samples, withIntermediateDirectories: true)
            if url.fragment != nil { try? d.write(to: f, options: .atomic) }
            else if FileManager.default.fileExists(atPath: one.path) || (try? d.write(to: one, options: .atomic)) != nil { unlink(f.path); link(one.path, f.path) }
        }
        return most < side ? small(CGImageSourceCreateWithData(d as CFData, nil), most) : i
    }

    /// About 11 KB each, and 150 KB for a large one. macOS empties this folder when the disk is full.
    // ponytail: the samples of covers that changed stay there; remove old ones if that ever adds up
    nonisolated(unsafe) static var samples = URL.cachesDirectory.appending(path: "ETA Player Covers")   // the tests have their own
    private static func named(_ d: Data) -> URL { samples.appending(path: SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() + ".jpg") }
    /// For an album in the library: its address ends with the cover's colour (Album.cover), so another cover has another sample.
    private static func sample(_ url: URL) -> URL? {
        url.fragment == nil ? sample(of: url, 160) : lock.withLock({ stale?.contains(url.path) ?? true }) ? nil : named(Data(url.absoluteString.utf8))
    }
    /// For any song: the dates and sizes of the files its cover can be in tell whether it changed, whoever did it. Asking a NAS for them takes a moment, reading the cover much longer. Nil: the song isn't there.
    private static func sample(of url: URL, _ side: Int) -> URL? {
        func seen(_ path: String) -> String? { var s = stat(); return stat(path, &s) == 0 ? "\(s.st_size) \(s.st_mtimespec.tv_sec).\(s.st_mtimespec.tv_nsec) \(s.st_ctimespec.tv_sec).\(s.st_ctimespec.tv_nsec)" : nil }
        guard let song = seen(url.path) else { return nil }
        let dir = url.deletingLastPathComponent()
        // A mix changes with its folder; and a cover beside the song counts for less once albums share the folder
        if let f = url.fragment, f.hasPrefix("mix") { return seen(dir.path).map { named(Data([dir.path, f, "\(side)", $0].joined(separator: "\n").utf8)) } }
        return named(Data(([url.path, "\(side)", song, SongTags.shared.contains(dir.path) ? "shared" : ""] + names.map { seen(dir.appendingPathComponent($0).path) ?? "" }).joined(separator: "\n").utf8))
    }

    /// For the top of the window: sharp. `most`: up to 700.
    static func large(_ url: URL, _ most: Int = 700) async -> NSImage? {
        await Task.detached(priority: .userInitiated) { await here(url, sample(of: url, 700), 700, most, 0.9) { sample(of: url, 700) } }.value
    }
    /// The covers in an album's folder, the first one goes before the others.
    static let names = ["cover.jpg", "cover.png", "folder.jpg", "folder.png", "front.jpg"]

    /// The colour the cover gives the window (CoverHue.swift).
    static func hue(_ url: URL) async -> Double? { await of(url)?.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap(CoverHue.of) }

    private static func read(_ url: URL, _ most: Int = 160) async -> NSImage? {
        if url.fragment?.hasPrefix("mix") == true, let i = mix(url, most) { return NSImage(cgImage: i, size: .zero) }
        let dir = url.deletingLastPathComponent()
        func beside(_ names: ArraySlice<String>) -> NSImage? { for n in names { if let i = small(CGImageSourceCreateWithURL(dir.appendingPathComponent(n) as CFURL, nil), most) { return i } }; return nil }
        if SongTags.chosen(url), let i = beside(names.prefix(2)) { return i }
        if let d = SongTags(url, picture: true)?.picture, let i = small(CGImageSourceCreateWithData(d as CFData, nil), most) { return i }
        let tags = (try? await AVURLAsset(url: url).load(.metadata)) ?? []   // macOS knows some others
        if let art = AVMetadataItem.metadataItems(from: tags, filteredByIdentifier: .commonIdentifierArtwork).first, let d = try? await art.load(.dataValue),
           let i = small(CGImageSourceCreateWithData(d as CFData, nil), most) { return i }
        return beside(names[...])
    }

    /// The covers of the songs in this one's folder side by side: nine, or four if there aren't that many. Nil if they all have the same, or none. Without the long songs, which stand alone, and those that say their album, which are in that one.
    // ponytail: only the first 60 files are looked at, and the same cover in two sizes counts as two
    static func mix(_ song: URL, _ side: Int) -> CGImage? {
        let dir = song.deletingLastPathComponent().path
        // The library's singles share no folder: their paths are in the address
        let named = song.fragment(percentEncoded: false).flatMap { $0.hasPrefix("mix,/") ? $0.dropFirst(4).components(separatedBy: "\n") : nil }
        let files = named ?? ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).filter { !$0.hasPrefix(".") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var seen: Set<Data> = [], all: [CGImage] = []
        for f in files.prefix(60) where all.count < 9 {
            autoreleasepool {
                guard let t = SongTags(URL(fileURLWithPath: named == nil ? dir + "/" + f : f, isDirectory: false), picture: true), named != nil || t.seconds < SongTags.long && t.album.isEmpty, let d = t.picture, seen.insert(Data(SHA256.hash(data: d))).inserted,
                      let i = small(CGImageSourceCreateWithData(d as CFData, nil), side / 2 + 1)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
                all.append(i)
            }
        }
        guard all.count > 1, let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let n = all.count == 9 ? 3 : 2, order = all.count == 2 ? [0, 1, 1, 0] : all.count == 3 ? [0, 1, 2, 0] : Array(0..<n * n), w = Double(side) / Double(n)
        c.interpolationQuality = .high
        for (k, i) in order.enumerated() {
            let r = CGRect(x: (Double(k % n) * w).rounded(), y: (Double(n - 1 - k / n) * w).rounded(), width: w.rounded(.up), height: w.rounded(.up)), p = all[i], s = r.width / Double(min(p.width, p.height))
            c.saveGState(); c.clip(to: r)   // one that isn't square fills its place, too
            c.draw(p, in: CGRect(x: r.midX - Double(p.width) * s / 2, y: r.midY - Double(p.height) * s / 2, width: Double(p.width) * s, height: Double(p.height) * s)); c.restoreGState()
        }
        return c.makeImage()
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
