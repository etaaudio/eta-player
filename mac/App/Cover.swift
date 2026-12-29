// The covers of the songs, and the colours they give the window. SPDX-License-Identifier: MIT
import AVFoundation
import AppKit
import CryptoKit

/// Album covers, small: cover.jpg or cover.png in the album's folder, else the picture in the song, else another one in the folder. Kept for the session, and the library's on this Mac: from a NAS each takes 20 times as long, and more while it wakes up.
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

    /// The song that played last: its large cover stays on this Mac, and shows while its disk is away.
    static func keep(_ song: URL?) async {
        lock.withLock { last = song?.path }
        guard let song, await Task.detached(operation: { sample(of: song, 700) != nil }).value else { return }   // away already: what is kept is its
        let has = await large(song) != nil
        await Task.detached { try? FileManager.default.removeItem(at: lastFile); if has, let f = sample(of: song, 700) { link(f.path, lastFile.path) } }.value
    }
    nonisolated(unsafe) private static var last: String?
    private static var lastFile: URL { samples.appending(path: "last.jpg") }
    private static func lastCover(_ url: URL, _ most: Int) async -> NSImage? {
        guard lock.withLock({ last == url.path }) else { return nil }
        return await Task.detached { access(url.path, F_OK) == 0 ? nil : small(CGImageSourceCreateWithURL(lastFile as CFURL, nil), most) }.value
    }

    static func of(_ url: URL) async -> NSImage? {
        if let i = kept.object(forKey: url as NSURL) { return i === none ? nil : i }
        let i = await Task.detached(priority: .utility) { await here(url, sample(url), 160, 160, 0.8) { sample(url) } }.value
        if let i { kept.setObject(i, forKey: url as NSURL) }
        else if await Task.detached(operation: { FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) }).value { kept.setObject(none, forKey: url as NSURL) }   // not while its drive is away
        if i == nil { return await lastCover(url, 160) }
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
        // A cover beside the song counts for less once albums share the folder
        return named(Data(([url.path, "\(side)", song, SongTags.shared.contains(dir.path) ? "shared" : ""] + names.map { seen(dir.appendingPathComponent($0).path) ?? "" }).joined(separator: "\n").utf8))
    }

    /// For the top of the window: sharp. `most`: up to 700.
    static func large(_ url: URL, _ most: Int = 700) async -> NSImage? {
        if let i = await Task.detached(priority: .userInitiated, operation: { await here(url, sample(of: url, 700), 700, most, 0.9) { sample(of: url, 700) } }).value { return i }
        return await lastCover(url, most)
    }
    /// The covers in an album's folder, the first one goes before the others.
    static let names = ["cover.jpg", "cover.png", "folder.jpg", "folder.png", "front.jpg"]

    /// The colour the cover gives the window (CoverHue.swift).
    static func hue(_ url: URL) async -> Double? { await of(url)?.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap(CoverHue.of) }

    private static func read(_ url: URL, _ most: Int = 160) async -> NSImage? {
        let dir = url.deletingLastPathComponent()
        func beside(_ names: ArraySlice<String>) -> NSImage? { for n in names { if let i = small(CGImageSourceCreateWithURL(dir.appendingPathComponent(n) as CFURL, nil), most) { return i } }; return nil }
        if SongTags.chosen(url), let i = beside(names.prefix(2)) { return i }
        if let d = await inside(url), let i = small(CGImageSourceCreateWithData(d as CFData, nil), most) { return i }
        return beside(names[...])
    }

    /// The picture in the song, as it is.
    static func inside(_ url: URL) async -> Data? {
        if let d = SongTags(url, picture: true)?.picture, CGImageSourceCreateWithData(d as CFData, nil).map(CGImageSourceGetCount) ?? 0 > 0 { return d }
        let tags = (try? await AVURLAsset(url: url).load(.metadata)) ?? []   // macOS knows some others
        guard let art = AVMetadataItem.metadataItems(from: tags, filteredByIdentifier: .commonIdentifierArtwork).first else { return nil }
        return try? await art.load(.dataValue)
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
