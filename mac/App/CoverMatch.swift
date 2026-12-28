// Songs whose tags don't say their album or artist, and pictures that lie about: which album each belongs to, told by its cover, or by its title and length. Only a list of best guesses; no file is touched. SPDX-License-Identifier: MIT
import AppKit
import Vision

struct CoverMatch: Codable, Equatable, Sendable {
    enum How: String, Codable { case name, look, title }
    let file: String, song: Bool          // else a picture
    let folder, artist, title: String     // of the album
    let how: How, far: Double             // 0: the same picture
    var sure: Bool                        // else only the best there is
    var have: String? = nil               // told by its title: the album has this song already, as FLAC

    struct Song: Sendable { let title, artist: String, seconds: Double, kind: String }
    struct Known: Sendable { let folder, artist, title: String, cover: URL?; var songs: [Song] = [] }
    struct Loose: Sendable { let file: String, song: Bool, artist: String; var title = "", seconds = 0.0 }   // artist: what its tags say, or nothing

    /// For Tidy Up Library to sort by.
    static let index = URL.applicationSupportDirectory.appending(path: "ETA Library/matches.json")
    static func save(_ all: [CoverMatch], to file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(all).write(to: file, options: .atomic)
    }
    static func open(_ file: URL) -> [CoverMatch] { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([CoverMatch].self, from: $0) } ?? [] }

    /// The pictures below this folder that are no album's: neither beside songs nor in a folder of an album's folder.
    static func pictures(in root: String, songs: Set<String>) -> [Loose] {
        let scan = FolderScan<String>(root, kinds: ["jpg", "jpeg", "png"], known: [:]) { u, _ in u.path }
        var all: [String] = []
        guard (try? scan.run { new, _, _ in all += new }) != nil else { return [] }   // away
        return all.filter { p in let d = (p as NSString).deletingLastPathComponent; return !songs.contains(d) && !songs.contains((d as NSString).deletingLastPathComponent) }.sorted().map { Loose(file: $0, song: false, artist: "") }
    }

    /// Measured with 394 covers, each cropped, darkened and at 90 pixels: the neural engine's print alone finds 261, its colours alone 386, both together 392. The right one is then 1.3 away and 2.0 at most, another one mostly more than 1.8;
    /// a good copy is below 1.0. So near and well before the second one counts as sure.
    private static let near = 1.0, ahead = 0.3

    // ponytail: every album's print is made anew each time, 8 ms each; keep them if that is ever too slow
    static func find(_ loose: [Loose], among known: [Known]) async -> [CoverMatch] {
        var prints: [(k: Known, p: Print, artist: String)] = [], found: [CoverMatch] = []
        for k in known { if Task.isCancelled { return [] }; if let p = await Print(k.cover) { prints.append((k, p, plain(k.artist))) } }
        let names = known.map { (k: $0, title: plain($0.title), artist: plain($0.artist)) }.filter { $0.title.count > 2 && $0.artist.count > 2 }.sorted { $0.title.count > $1.title.count }
        let titles = byTitle(loose, known)
        for l in loose {
            if Task.isCancelled { return [] }
            func match(_ k: Known, _ how: How, _ far: Double, _ sure: Bool) { found.append(CoverMatch(file: l.file, song: l.song, folder: k.folder, artist: k.artist, title: k.title, how: how, far: far, sure: sure)) }
            // Its own name and its folder's say it: nothing to compare
            let words = plain((l.file as NSString).pathComponents.suffix(2).joined(separator: " "))
            if !l.song, let n = names.first(where: { words.contains($0.title) && words.contains($0.artist) }) { match(n.k, .name, 0, true); continue }
            // What the title says goes before a guess by the cover. Where both are certain of another album, neither is
            let from = found.count
            defer {
                if var t = titles[l.file] {
                    if found.count == from { found.append(t) }
                    else if (found[from].title, found[from].artist) == (t.title, t.artist) { t.sure = t.sure || found[from].sure; found[from] = t }
                    else if !found[from].sure { found[from] = t } else if t.sure { found[from].sure = false }
                }
            }
            guard let p = await Print(l.song ? URL(fileURLWithPath: l.file, isDirectory: false) : nil, picture: l.song ? nil : l.file) else { continue }
            let who = plain(l.artist)   // an artist that is known isn't guessed
            let near = prints.filter { who.isEmpty || $0.artist == who }.map { ($0.k, $0.p.far(p)) }.sorted { $0.1 < $1.1 }
            guard let best = near.first else { continue }
            // Copies of an album have the same cover: they are no second one
            let second = near.dropFirst().first { plain($0.0.title) != plain(best.0.title) || plain($0.0.artist) != plain(best.0.artist) }?.1 ?? .infinity
            match(best.0, .look, best.1, best.1 < Self.near && second - best.1 > ahead)
        }
        return found
    }

    /// By a title that only one artist here has, and a length within 2 seconds. Measured with songs whose tags are known: that alone was right for 169 and wrong for 8, so it is a guess.
    /// Where two songs or more of a folder say the same album it was right for all 95.
    private static func byTitle(_ loose: [Loose], _ known: [Known]) -> [String: CoverMatch] {
        func words(_ s: String) -> String { plain(s).filter { $0 != "'" && $0 != "’" }.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ") }
        func who(_ s: String) -> String { let w = words(s); return w.hasPrefix("the ") ? String(w.dropFirst(4)) : w }
        func album(_ k: Int) -> String { plain(known[k].title) + "\n" + plain(known[k].artist) }
        let want = Set(loose.map { words($0.title) }).subtracting([""])
        var by: [String: [(k: Int, s: Song, who: String)]] = [:]
        for (k, a) in known.enumerated() { for s in a.songs { let t = words(s.title), w = who(s.artist); if want.contains(t), !w.isEmpty, w != "various artists" { by[t, default: []].append((k, s, w)) } } }
        var hits: [(l: Loose, all: [(k: Int, s: Song, who: String)])] = [], count: [String: Int] = [:]
        func folder(_ l: Loose) -> String { (l.file as NSString).deletingLastPathComponent }
        for l in loose where l.song {
            guard let all = by[words(l.title)], Set(all.map(\.who)).count == 1, l.artist.isEmpty || who(l.artist) == all[0].who else { continue }
            let near = all.filter { abs($0.s.seconds - l.seconds) <= 2 }
            if near.isEmpty { continue }
            hits.append((l, near)); for a in Set(near.map { album($0.k) }) { count[folder(l) + "\n" + a, default: 0] += 1 }
        }
        var out: [String: CoverMatch] = [:]
        for (l, all) in hits {
            let best = all.max { count[folder(l) + "\n" + album($0.k)]! < count[folder(l) + "\n" + album($1.k)]! }!, a = known[best.k]
            out[l.file] = CoverMatch(file: l.file, song: true, folder: a.folder, artist: a.artist, title: a.title, how: .title, far: abs(best.s.seconds - l.seconds), sure: count[folder(l) + "\n" + album(best.k)]! > 1, have: best.s.kind)
        }
        return out
    }
    private static func plain(_ s: String) -> String { s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// What a cover looks like: Apple's own print of it, and its colours in 12 by 12 spots.
    struct Print: Sendable {
        let look: [Float], colours: [Float]

        /// Of a song as the library shows it, so mostly from this Mac.
        init?(_ song: URL?, picture: String? = nil) async {
            let i = if let song { await Cover.of(song) } else { await Task.detached { picture.flatMap { Cover.small(CGImageSourceCreateWithURL(URL(fileURLWithPath: $0) as CFURL, nil), 160) } }.value }
            guard let c = i?.cgImage(forProposedRect: nil, context: nil, hints: nil), min(c.width, c.height) >= 60, max(c.width, c.height) * 4 <= min(c.width, c.height) * 5 else { return nil }   // no icon, and no scan of front and back
            let r = VNGenerateImageFeaturePrintRequest()
            guard (try? VNImageRequestHandler(cgImage: c).perform([r])) != nil, let o = r.results?.first, o.elementType == .float else { return nil }
            look = o.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
            let n = 12; var px = [UInt8](repeating: 0, count: n * n * 4)
            px.withUnsafeMutableBytes {
                let g = CGContext(data: $0.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
                g?.interpolationQuality = .high; g?.draw(c, in: CGRect(x: 0, y: 0, width: n, height: n))
            }
            var v: [Float] = []   // without how light it is all over
            for k in 0..<3 { let one = stride(from: k, to: px.count, by: 4).map { Float(px[$0]) }, m = one.reduce(0, +) / Float(one.count); v += one.map { $0 - m } }
            let l = max(v.reduce(0) { $0 + $1 * $1 }.squareRoot(), 1); colours = v.map { $0 / l }
        }
        func far(_ o: Print) -> Double { look.count == o.look.count ? Self.far(look, o.look) + Self.far(colours, o.colours) : .infinity }
        private static func far(_ a: [Float], _ b: [Float]) -> Double { Double(zip(a, b).reduce(Float(0)) { $0 + ($1.0 - $1.1) * ($1.0 - $1.1) }.squareRoot()) }
    }
}
