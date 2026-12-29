// What is in an album's folder, for Album Art: its songs, and the artist and title to search for when the tags don't say. SPDX-License-Identifier: MIT
import Foundation

struct AlbumInside: Equatable, Sendable {
    struct Song: Equatable, Identifiable, Sendable { let id: String, name: String, seconds: Double }
    var songs: [Song] = [], artist = "", title = ""
    var guessed = false             // the artist or the title comes from names, not from tags
    var others: [String] = []       // more titles it could have

    /// Its songs in order; those of "CD 1" and the like if it has none itself.
    static func files(_ folder: String, _ kinds: Set<String>) -> [URL] {
        func inside(_ d: URL) -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending } }
        func songs(_ l: [URL]) -> [URL] { l.filter { kinds.contains($0.pathExtension.lowercased()) } }
        let here = inside(URL(fileURLWithPath: folder)), found = songs(here)
        return found.isEmpty ? here.filter(\.hasDirectoryPath).flatMap { songs(inside($0)) } : found
    }

    /// Reads the disk: not for the main thread. artist, title: what the tags say, or nothing. shared: other albums are in the same folder.
    // ponytail: of a folder with more songs only the first 200 are read; the engine could name an album's songs
    static func read(_ folder: String, artist: String, title: String, shared: Bool, kinds: Set<String>) -> AlbumInside {
        var a = AlbumInside(), tagged: [String] = [], artists: [String] = [], titles: [String] = []
        for u in files(folder, kinds).prefix(200) {
            let t = SongTags(u), n = SongTags.named(u)
            if shared, (t?.album ?? "").lowercased() != title.lowercased() { continue }
            a.songs.append(Song(id: u.path, name: t.map { $0.title.isEmpty ? n.title : $0.title } ?? n.title, seconds: t?.seconds ?? 0))
            tagged.append(t.map { $0.albumArtist.isEmpty ? $0.artist : $0.albumArtist } ?? "")
            artists.append(n.artist); titles.append(n.album)
        }
        a.artist = artist.isEmpty ? most(tagged) : artist
        if a.artist.isEmpty { a.artist = most(artists.map { Int($0) == nil ? $0 : "" }); a.guessed = !a.artist.isEmpty }   // "1976 - A Room at the Harbour" isn't by 1976
        a.title = title
        if title.isEmpty {
            let name = SongTags.clean((folder as NSString).lastPathComponent).replacingOccurrences(of: #"^(19|20)\d\d *- *(?=\D)"#, with: "", options: .regularExpression)
            a.title = most(titles).replacingOccurrences(of: #"^(19|20)\d\d *- *(?=\D)"#, with: "", options: .regularExpression)
            if a.title.isEmpty { a.title = name }
            a.guessed = true
            if name != a.title { a.others = [name] }
        }
        return a
    }

    /// What more than half of them say.
    private static func most(_ all: [String]) -> String {
        Dictionary(all.map { ($0, 1) }, uniquingKeysWith: +).first { !$0.key.isEmpty && $0.value * 2 > all.count }?.key ?? ""
    }
}
