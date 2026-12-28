// mac/App/Cover.swift: which colour a cover gives the window, and which covers are too big. make -C mac test-app
// SPDX-License-Identifier: MIT
import AppKit

@main struct Test {
    static func main() async {
        var bad = 0
        func ck(_ what: String, _ ok: Bool) { if !ok { bad += 1; print("FAIL \(what)") } }
        func px(_ parts: (Int, [UInt8])...) -> [UInt8] { parts.flatMap { n, c in (0..<n).flatMap { _ in c + [255] } } }
        func near(_ a: Double, _ b: Double) -> Bool { let d = abs(a - b); return min(d, 1 - d) < 0.02 }
        let black: [UInt8] = [0, 0, 0], grey: [UInt8] = [128, 128, 128], red: [UInt8] = [220, 30, 30], blue: [UInt8] = [30, 60, 220], gold: [UInt8] = [230, 180, 30]

        func gives(_ px: [UInt8], _ want: Double) -> Bool { CoverHue.strongest(px).map { near($0, want) } ?? false }
        ck("black and grey give none", CoverHue.strongest(px((300, black), (276, grey))) == nil)
        ck("a small gold seal on black gives gold", gives(px((560, black), (16, gold)), 0.125))
        ck("the bigger colour wins", gives(px((400, red), (176, blue)), 0) && gives(px((176, red), (400, blue)), 0.64))
        ck("red on both sides of zero is one red", gives(px((200, [220, 30, 45]), (200, [220, 45, 30]), (300, blue)), 0))

        // The picture inside a DSF file: a back cover, then the front one, described in Latin-1 and in UTF-16.
        func be(_ n: Int) -> [UInt8] { (0..<4).map { UInt8(n >> (24 - 8 * $0) & 255) } }
        func frame(_ id: String, _ b: [UInt8]) -> [UInt8] { Array(id.utf8) + be(b.count) + [0, 0] + b }
        func dsf(_ frames: [UInt8]) -> SongTags { let u = FileManager.default.temporaryDirectory.appendingPathComponent("eta-cover-test-\(getpid()).dsf"); defer { try? FileManager.default.removeItem(at: u) }; write(frames, u); return SongTags(u, picture: true)! }
        func write(_ frames: [UInt8], _ u: URL) {
            let n = frames.count, size = [21, 14, 7, 0].map { UInt8(n >> $0 & 127) }
            let parts: [[UInt8]] = [Array("DSD ".utf8), [UInt8](repeating: 0, count: 16), [80, 0, 0, 0, 0, 0, 0, 0], Array("fmt ".utf8),   // as one sum, older Swift gave up type-checking it
                                    [52, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 2, 0, 0, 0, 0, 0x11, 0x2b, 0, 1], [UInt8](repeating: 0, count: 19), Array("ID3".utf8), [3, 0, 0], size, frames]
            let file = Array(parts.joined())
            try! Data(file).write(to: u)
        }
        let mime = Array("image/png".utf8) + [0]
        let back = frame("APIC", [0] + mime + [4] + Array("Back".utf8) + [0, 7, 7]), front = frame("APIC", [1] + mime + [3, 0xff, 0xfe, 65, 0, 0, 0, 9, 0, 9])
        let t = dsf(frame("TIT2", [0] + Array("Song".utf8)) + back + front)
        ck("the front cover, and the title beside it", t.picture == Data([9, 0, 9]) && t.title == "Song")
        ck("another picture where there is no front", dsf(back).picture == Data([7, 7]))
        ck("a broken picture gives none", dsf(frame("APIC", [1] + mime + [3, 65])).picture == nil && dsf(frame("APIC", [0, 65])).picture == nil)

        Cover.samples = FileManager.default.temporaryDirectory.appendingPathComponent("eta-samples-\(getpid())"); let nas = Cover.samples.appendingPathExtension("nas")
        defer { for d in [Cover.samples, nas] { try? FileManager.default.removeItem(at: d) } }
        // A cover in the album's folder: shown, unless opening it would need too much memory.
        func cover(_ side: Int) async -> NSImage? {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eta-cover-test-\(getpid())-\(side)")
            try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
            let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
            let d = CGImageDestinationCreateWithURL(dir.appendingPathComponent("cover.png") as CFURL, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(d, c.makeImage()!, nil)
            precondition(CGImageDestinationFinalize(d))
            return await Cover.of(dir.appendingPathComponent("song.wav"))
        }
        let normal = await cover(600), huge = await cover(8000)
        ck("a normal cover is shown, small", normal?.size == NSSize(width: 160, height: 160))
        ck("one of 64 million pixels counts as none", huge == nil)
        // The library's covers are kept on this Mac: shown while the NAS is off, and anew when the cover is another.
        try? FileManager.default.removeItem(at: Cover.samples)
        try! FileManager.default.createDirectory(at: nas, withIntermediateDirectories: true)
        let c = CGContext(data: nil, width: 600, height: 600, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!, file = nas.appendingPathComponent("cover.png")
        let d = CGImageDestinationCreateWithURL(file as CFURL, "public.png" as CFString, 1, nil)!; CGImageDestinationAddImage(d, c.makeImage()!, nil); precondition(CGImageDestinationFinalize(d))
        let song = nas.appendingPathComponent("song.wav"), old = URL(string: "#0.1,0.5", relativeTo: song)!.absoluteURL, new = URL(string: "#0.7,0.5", relativeTo: song)!.absoluteURL
        func files() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: Cover.samples.path).count) ?? 0 }
        let first = await Cover.of(old), plain = await Cover.of(song); ck("a library's cover is kept, one of a song that isn't there isn't", first != nil && plain != nil && files() == 1)
        try! FileManager.default.removeItem(at: file); Cover.kept.removeAllObjects()
        let off = await Cover.of(old), other = await Cover.of(new); ck("it shows without the NAS, and only for the cover it was", off?.size == NSSize(width: 160, height: 160) && other == nil && files() == 1)
        func picture(_ side: Int, _ type: String) -> Data {
            let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!, o = NSMutableData()
            let d = CGImageDestinationCreateWithData(o, type as CFString, 1, nil)!; CGImageDestinationAddImage(d, c.makeImage()!, nil); precondition(CGImageDestinationFinalize(d)); return o as Data
        }
        // Its drive is away at first, then back; one that has none isn't looked for again.
        let far = nas.appendingPathExtension("far"), there = far.appendingPathComponent("song.wav"), before = await Cover.of(there); try! FileManager.default.createDirectory(at: far, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: far) }
        try! picture(90, "public.png").write(to: far.appendingPathComponent("cover.png")); let after = await Cover.of(there); ck("no cover isn't final while the drive is away", before == nil && after?.size.width == 90)
        let bare = nas.appendingPathComponent("bare.wav"), nothing = await Cover.of(bare); try! picture(90, "public.png").write(to: file); let still = await Cover.of(bare); ck("but it is, where there is none", nothing == nil && still == nil); try! FileManager.default.removeItem(at: file)
        // Another cover is saved, and undone. The list reads each before the library has seen it, so still under the address of the one before.
        func save(_ side: Int) { try! picture(side, "public.png").write(to: file) }
        try? FileManager.default.removeItem(at: Cover.samples)
        save(100); let a = URL(string: "#0.2,0.5", relativeTo: song)!.absoluteURL, b = URL(string: "#0.3,0.5", relativeTo: song)!.absoluteURL
        func wide(_ u: URL) async -> CGFloat? { Cover.kept.removeAllObjects(); return await Cover.of(u)?.size.width }
        let one = await wide(a); save(50); Cover.forget(a); let two = (await wide(a), await wide(b)); save(100); Cover.forget(b); let three = (await wide(b), await wide(a)); save(50); Cover.forget(a); let four = (await wide(a), await wide(b))
        ck("a cover saved, undone and saved again: \(one ?? 0) \(two) \(three) \(four)", one == 100 && two == (50, 50) && three == (100, 100) && four == (50, 50))
        ck("no wrong one is kept for the next start", files() == 0)
        let next = URL(string: "other.wav#0.2,0.5", relativeTo: song)!.absoluteURL; _ = await Cover.of(next); ck("other albums keep theirs", files() == 1)
        Cover.forget(); _ = await Cover.of(next); ck("after an undo of anything, none is kept", files() == 0)

        // Large ones are kept, too, and never shown once the cover is another, whoever changed it and however.
        func large() async {
            let dir = nas.appendingPathComponent("Large"), cover = dir.appendingPathComponent("cover.png"), song = dir.appendingPathComponent("1.dsf"), next = dir.appendingPathComponent("2.dsf")
            try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); try? FileManager.default.removeItem(at: Cover.samples)
            func inside(_ side: Int, _ u: URL) { write(frame("APIC", [0] + mime + [3, 0] + [UInt8](picture(side, "public.png"))), u) }
            func wide(_ u: URL, _ most: Int = 700) async -> CGFloat { await Cover.large(u, most)?.size.width ?? 0 }
            inside(900, song); inside(900, next)
            let one = (await wide(song), await wide(next), await wide(song, 320))
            ck("a large cover is kept, one file for two songs: \(one), \(files())", one == (700, 700, 320) && files() == 3)
            // What is shown now comes from the Mac: another picture under the sample's name is shown.
            for f in try! FileManager.default.contentsOfDirectory(at: Cover.samples, includingPropertiesForKeys: nil) { try! picture(33, "public.jpeg").write(to: f) }
            let kept = await wide(song); ck("and isn't read again", kept == 33)
            inside(500, song); let new = (await wide(song), await wide(next)); ck("another cover in the song: \(new)", new == (500, 33))
            write([], song); try! picture(400, "public.png").write(to: cover); let beside = await wide(song)
            try! picture(300, "public.png").write(to: cover); let over = await wide(song)   // the same file, so its folder has the date it had
            ck("another cover beside it: \(beside) \(over)", beside == 400 && over == 300)
            Cover.forget(); let forgot = await wide(song); ck("forgotten, it is read again", forgot == 300)
            try! FileManager.default.removeItem(at: dir); let away = await wide(song); ck("none while the drive is away", away == 0)
        }

        func paint(_ side: Int, _ seed: Int, _ type: String = "public.png", cut: Int = 0) -> Data {   // nine fields in colours of its own
            let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!, w = side / 3 + 1
            for k in 0..<9 { let v = (seed * 7919 + k * 104_729) % 997; c.setFillColor(CGColor(srgbRed: Double(v % 10) / 9, green: Double(v / 10 % 10) / 9, blue: Double(v / 100) / 9, alpha: 1)); c.fill(CGRect(x: k % 3 * w, y: k / 3 * w, width: w, height: w)) }
            let i = c.makeImage()!.cropping(to: CGRect(x: cut, y: cut, width: side - 2 * cut, height: side - 2 * cut))!, o = NSMutableData(), d = CGImageDestinationCreateWithData(o, type as CFString, 1, nil)!
            CGImageDestinationAddImage(d, i, [kCGImageDestinationLossyCompressionQuality: 0.6] as CFDictionary); precondition(CGImageDestinationFinalize(d)); return o as Data
        }
        func tagged(_ art: Data?, _ u: URL) { try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); write(art.map { frame("APIC", [0] + mime + [3, 0] + [UInt8]($0)) } ?? frame("TIT2", [0] + Array("Song".utf8)), u) }

        // In Unsorted an album is a mix: its cover is made of those of its songs, and each song has its own.
        func mix() async {
            let dir = nas.appendingPathComponent("Unsorted/F1"), one = dir.appendingPathComponent("1.dsf"), cover = URL(string: "#mix,0.1,0.5", relativeTo: one)!.absoluteURL
            func colour(_ i: NSImage?, _ x: Double, _ y: Double) -> [Int] { let b = i?.cgImage(forProposedRect: nil, context: nil, hints: nil).map(NSBitmapImageRep.init(cgImage:)), c = b?.colorAt(x: Int(x * Double(b!.pixelsWide)), y: Int(y * Double(b!.pixelsHigh))); return c.map { [Int($0.redComponent * 9.9), Int($0.greenComponent * 9.9), Int($0.blueComponent * 9.9)] } ?? [] }
            func plain(_ r: Double, _ g: Double, _ b: Double) -> Data { let c = CGContext(data: nil, width: 300, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!; c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 300, height: 300)); return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])! }
            tagged(plain(1, 0, 0), one); tagged(plain(1, 0, 0), dir.appendingPathComponent("2.dsf")); try! picture(90, "public.png").write(to: dir.appendingPathComponent("cover.png"))
            let same = await Cover.large(cover); ck("songs with one cover: no mix of it", same?.size.width == 300)
            tagged(plain(0, 0, 1), dir.appendingPathComponent("3.dsf"))
            let two = await Cover.large(cover); func at(_ i: NSImage?) -> [Int] { [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)].map { x, y in let c = colour(i, x, y); return c.isEmpty ? -1 : c[0] > c[2] ? 1 : 3 } }
            ck("two covers, side by side: \(at(two))", two?.size == NSSize(width: 700, height: 700) && at(two) == [1, 3, 3, 1])
            let own = await Cover.large(one); ck("a song of it has its own, not cover.png", own?.size.width == 300 && at(own) == [1, 1, 1, 1])
            write(frame("TALB", [0] + Array("Else".utf8)) + frame("APIC", [0] + mime + [3, 0] + [UInt8](plain(0, 1, 0))), dir.appendingPathComponent("0.dsf"))
            Cover.forget(); let still = Cover.mix(one, 700).map { NSImage(cgImage: $0, size: .zero) }; ck("one that says its album isn't in it: \(at(still))", at(still) == [1, 3, 3, 1])
            for k in 4...12 { tagged(paint(300, k), dir.appendingPathComponent("\(k).dsf")) }
            // The library's singles share no folder: their paths are in the address
            let far = nas.appendingPathComponent("Unsorted/Far, 50%/ü.dsf"); tagged(plain(0, 0, 1), far)
            let singles = await Cover.of(URL(string: "#mix," + "\(one.path)\n\(far.path)".addingPercentEncoding(withAllowedCharacters: .alphanumerics)!, relativeTo: one)!.absoluteURL); ck("covers of songs in two folders: \(at(singles))", at(singles) == [1, 3, 3, 1])
            Cover.forget(); let nine = Cover.mix(one, 900); ck("nine of many", nine?.width == 900)
            let before = await Cover.of(cover); ck("and small", before?.size.width == 160)
        }

        // What has no tags goes to the album whose cover it has.
        func match() async {
            let top = nas.appendingPathComponent("Match"), known = (1...12).map { k in
                let s = top.appendingPathComponent("Artist \(k % 3)/Album number \(k)/1.dsf"); tagged(paint(600, k), s)
                return CoverMatch.Known(folder: s.deletingLastPathComponent().path, artist: "Artist \(k % 3)", title: "Album number \(k)", cover: s)
            }
            func put(_ d: Data, _ name: String) -> String { let u = top.appendingPathComponent(name); try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true); try! d.write(to: u); return u.path }
            let lost = top.appendingPathComponent("Lost/x.dsf"), none = top.appendingPathComponent("Lost/none.dsf"); tagged(paint(200, 5, "public.jpeg", cut: 4), lost); tagged(nil, none)
            let copy = put(paint(150, 7, "public.jpeg", cut: 3), "Pictures/scan.jpg"), named = put(paint(300, 40), "Pictures/ARTIST 2 - album number 8.png"), other = put(paint(300, 77), "Pictures/holiday.jpg"), icon = put(paint(30, 3), "Pictures/icon.png")
            _ = put(paint(300, 9), "Artist 0/Album number 9/Artwork/back.jpg"); _ = put(paint(300, 9), "Artist 0/Album number 9/more.jpg")
            let files = CoverMatch.pictures(in: top.path, songs: Set(known.map(\.folder) + [lost.deletingLastPathComponent().path]))
            ck("pictures of albums aren't loose: \(files.map { ($0.file as NSString).lastPathComponent })", Set(files.map(\.file)) == [copy, named, other, icon])
            let all = await CoverMatch.find([.init(file: lost.path, song: true, artist: ""), .init(file: none.path, song: true, artist: "")] + files, among: known)
            func of(_ f: String) -> CoverMatch? { all.first { $0.file == f } }
            ck("a song by its cover: \(of(lost.path).map { "\($0.title) \($0.far)" } ?? "")", of(lost.path)?.title == "Album number 5" && of(lost.path)?.sure == true && of(lost.path)?.song == true)
            ck("a picture by its look: \(of(copy).map { "\($0.title) \($0.far)" } ?? "")", of(copy)?.title == "Album number 7" && of(copy)?.sure == true)
            ck("one by its name, whatever is on it", of(named)?.title == "Album number 8" && of(named)?.how == .name)
            ck("another one is only a guess: \(of(other)?.far ?? 0)", of(other) != nil && of(other)?.sure == false)
            ck("no cover, or an icon: no guess", of(none.path) == nil && of(icon) == nil)
            let who = await CoverMatch.find([.init(file: lost.path, song: true, artist: "ARTIST 1")], among: known); ck("not to another artist than its tags say", who.first?.artist == "Artist 1" && who.first?.sure == false)
            // Without a cover: by title and length, certain if two songs of a folder say the same album
            func song(_ t: String, _ a: String, _ s: Double) -> CoverMatch.Song { .init(title: t, artist: a, seconds: s, kind: "FLAC") }
            func bare(_ f: String, _ t: String, _ s: Double, _ a: String = "") -> CoverMatch.Loose { .init(file: "/m/" + f, song: true, artist: a, title: t, seconds: s) }
            let black = CoverMatch.Known(folder: "/m/ACDC", artist: "AC/DC", title: "Back In Black", cover: nil, songs: [song("Back In Black", "AC/DC", 255.6), song("Hells Bells", "AC/DC", 312.3), song("Home", "AC/DC", 200), song("Shake A Leg", "AC/DC", 245)])
            let home = CoverMatch.Known(folder: "/m/Other", artist: "Other", title: "Rooms", cover: nil, songs: [song("Home", "The Other", 200)])
            let t = await CoverMatch.find([bare("u/1.mp3", "Back in Black", 254.4), bare("u/2.mp3", "Hells Bells", 312.5), bare("u/3.mp3", "Home", 200), bare("v/4.mp3", "Shake a Leg", 246), bare("v/5.mp3", "Hells Bells", 330), bare("v/6.mp3", "Hells Bells", 312, "Somebody")], among: [black, home])
            ck("by title and length: \(t.map { "\($0.file) \($0.sure)" })", t.map { "\($0.file) \($0.title) \($0.how) \($0.sure) \($0.have ?? "")" } == ["/m/u/1.mp3 Back In Black title true FLAC", "/m/u/2.mp3 Back In Black title true FLAC", "/m/v/4.mp3 Back In Black title false FLAC"])
            let at = nas.appendingPathComponent("index/matches.json"); try! CoverMatch.save(all, to: at); ck("kept for Tidy Up Library", CoverMatch.open(at) == all && all.count == 4)
            let away = CoverMatch.pictures(in: top.path + "/gone", songs: []); ck("a folder that is away has none", away.isEmpty)
        }

        // Tidy Up's Covers: the picture inside the songs goes beside them as it is, and nothing that is there changes.
        func copies() {
            let png = picture(900, "public.png"), jpeg = picture(80, "public.jpeg"), top = nas.appendingPathComponent("Albums")
            func album(_ name: String, _ art: Data, _ there: [String] = []) -> CoverCopy {
                let d = top.appendingPathComponent(name), song = d.appendingPathComponent("1.dsf"); try! FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                write(frame("APIC", [0] + mime + [3, 0] + [UInt8](art)), song); for n in there { try! Data("mine".utf8).write(to: d.appendingPathComponent(n)) }
                return CoverCopy(folder: d.path, title: name, artist: "", song: song, cover: song)
            }
            func list(_ c: CoverCopy) -> [String] { try! FileManager.default.contentsOfDirectory(atPath: c.folder).sorted() }
            func found(_ all: [CoverCopy]) -> [String] { CoverCopy.lacking(all).map(\.title) }
            let a = album("A", png), b = album("B", jpeg), text = album("Text", Data("no picture".utf8)), shared = album("Shared", png)
            var plain = album("Plain", png); plain.cover = nil
            let have = ["cover.jpg", "cover.png", "folder.jpg", "folder.png", "front.jpg", "Cover.JPG", "Folder.jpg"].enumerated().map { album("Has \($0)", png, [$1]) }
            let away = CoverCopy(folder: top.path + "/Away", title: "Away", artist: "", song: top.appendingPathComponent("Away/1.dsf"), cover: a.song)
            ck("only albums of their own with a cover, and none beside it", found([a, b, shared, shared, plain, away] + have) == ["A", "B"])

            // The library reads such a folder's list once more, no song, and then never again.
            struct None {}
            func old() { for d in [top.path, a.folder, b.folder] { var t = [timeval(tv_sec: time(nil) - 99, tv_usec: 0), timeval(tv_sec: time(nil) - 99, tv_usec: 0)]; utimes(d, &t) } }
            func scan(_ known: [String: Double], _ dates: [String: Double]) -> (listed: Set<String>, read: [String: Double], dates: [String: Double]) {
                let s = FolderScan<(String, Double)>(top.path, kinds: ["dsf"], known: known, dates: dates) { ($0.path, $1) }; var read: [String: Double] = [:]
                let f = try! s.run { n, _, _ in for (p, c) in n { read[p] = c } }; return (f.listed, read, f.dates)
            }
            for c in [a, b] { try! FileManager.default.setAttributes([.modificationDate: Date() - 300], ofItemAtPath: c.song.path) }
            for d in try! FileManager.default.subpathsOfDirectory(atPath: top.path) + [""] { var t = [timeval(tv_sec: time(nil) - 200, tv_usec: 0), timeval(tv_sec: time(nil) - 200, tv_usec: 0)]; utimes(top.path + "/" + d, &t) }
            let before = scan([:], [:])
            ck("saved", a.save() && b.save()); old()
            ck("the very bytes: \(list(a)) \(list(b))", (try? Data(contentsOf: URL(fileURLWithPath: a.folder + "/cover.png"))) == png && (try? Data(contentsOf: URL(fileURLWithPath: b.folder + "/cover.jpg"))) == jpeg && list(a) == ["1.dsf", "cover.png"] && list(b) == ["1.dsf", "cover.jpg"])
            let after = scan(before.read, before.dates), later = scan(before.read, after.dates)
            ck("no scan without end: \(after.listed.count) \(after.read.count) \(later.listed.count)", after.listed.isSuperset(of: [a.folder, b.folder]) && after.listed.count <= 3 && after.read.isEmpty && later.listed.isEmpty)

            ck("not twice, and it isn't offered again", !a.save() && found([a, b]).isEmpty)
            for c in have { let l = list(c); ck("\(l[1]) stays", !c.save() && list(c) == l && (try? Data(contentsOf: URL(fileURLWithPath: c.folder + "/" + l.first { $0 != "1.dsf" }!))) == Data("mine".utf8)) }
            ck("what is no picture isn't saved", !text.save() && list(text) == ["1.dsf"])
            chmod(shared.folder, 0o555); ck("nor into a locked folder", !shared.save() && list(shared) == ["1.dsf"]); chmod(shared.folder, 0o755)
            ck("nor into one that is away", !away.save() && !FileManager.default.fileExists(atPath: away.folder))
            // A link to nowhere has the name, though nothing can be read there: it isn't followed
            let link = album("Link", png); symlink(top.path + "/elsewhere.png", link.folder + "/cover.png")
            ck("nor through a link", !link.save() && !FileManager.default.fileExists(atPath: top.path + "/elsewhere.png"))
        }

        // cover.jpg goes before the picture in a song. Where several albums share the folder, only one chosen in Album Art does.
        let mark = Data("ETA chosen cover".utf8), jpeg = picture(80, "public.jpeg"), png = picture(80, "public.png"), at = png.startIndex + 33
        var text = Data([0, 0, 0, 24]) + Data("tEXtComment\0".utf8) + mark
        let crc = text.dropFirst(4).reduce(~UInt32(0)) { c, b in (0..<8).reduce(c ^ UInt32(b)) { x, _ in x & 1 == 1 ? x >> 1 ^ 0xEDB8_8320 : x >> 1 } } ^ ~0
        text += Data([24, 16, 8, 0].map { UInt8(crc >> $0 & 255) })
        let dsd = nas.appendingPathComponent("song.dsf"); write(frame("APIC", [0] + mime + [3, 0] + [UInt8](picture(40, "public.png"))), dsd)   // 40 wide in the song, 80 beside it
        var jpegChosen = Data(jpeg.prefix(2)); jpegChosen += Data([0xFF, 0xFE, 0, 18]); jpegChosen += mark; jpegChosen += jpeg.dropFirst(2)
        var pngChosen = Data(png[..<at]); pngChosen += text; pngChosen += png[at...]
        try? FileManager.default.removeItem(at: file)
        for (name, usual, chosen) in [("cover.jpg", jpeg, jpegChosen), ("cover.png", png, pngChosen)] {
            let f = nas.appendingPathComponent(name); defer { try? FileManager.default.removeItem(at: f) }
            for (shared, data, side) in [(false, usual, 80), (false, chosen, 80), (false, Data(chosen.prefix(20)), 40), (true, usual, 40), (true, chosen, 80)] {
                SongTags.shared = shared ? [nas.path] : []; try! data.write(to: f); let i = await Cover.large(dsd); ck("\(name), \(data.count) bytes, \(shared): \(i?.size.width ?? 0), not \(side) wide", i?.size.width == CGFloat(side))
            }
            SongTags.shared = []
        }
        await large(); copies(); await mix(); await match()
        print(bad == 0 ? "ok   a cover's colour" : "\(bad) failed"); exit(bad == 0 ? 0 : 1)
    }
}
