// The library for the remote: sends the list once and again when it changed, and the covers that are asked for. SPDX-License-Identifier: MIT
import Combine
import SwiftUI

/// What travels: the songs of every album, and the looks of their covers by album.
struct Shelf: Codable { var songs: [LibrarySong], looks: [String: Look] }

@MainActor final class RemoteLibrary {
    var library: MusicLibrary? { didSet { watch = library?.$albums.sink { [weak self] _ in self?.byID = nil; self?.changed = true } } }
    var pause = 20.0   // seconds between two versions: while a new folder is read it changes all the time
    private var watch: AnyCancellable?, changed = true, packing = false, packedAt = Date.distantPast
    private var packed: (data: Data, version: String)?
    private var byID: [Album.ID: Album]?
    private var has: [ObjectIdentifier: String] = [:]   // the version each phone has, "" for none; those that never ask aren't here
    private var busy: [ObjectIdentifier: Int] = [:]     // covers it waits for

    /// Only albums of the library: a phone can't name a file.
    func album(_ id: String?) -> Album? {
        if byID == nil { byID = library.map { Dictionary($0.parts.map { ($0.id, $0) }) { a, _ in a } } }
        return id.flatMap { byID?[$0] }
    }

    /// What to play from song `at` of this folder's album: the songs around it in the album it is part of now, or else the folder's.
    func songs(_ id: String?, at: Int) -> (all: [URL], from: Int)? {
        guard let a = album(id) else { return nil }
        let at = min(max(at, 0), a.songs.count - 1), path = a.songs[at].path
        for b in library?.albums ?? [] { if let i = b.songs.firstIndex(where: { $0.path == path }) { let v = b.version(of: i); return (b.songs[v].map(\.url), i - v.lowerBound) } }
        return (a.songs.map(\.url), at)
    }

    func asked(_ k: Press, _ w: Wire<Press>) {
        let me = ObjectIdentifier(w)
        if k.key == .library { has[me] = k.id ?? ""; tell([w]); return }
        guard k.key == .cover, let id = k.id, busy[me, default: 0] < 16 else { return }
        let large = k.at ?? 0 > 200
        guard let a = album(id) else { return w.send(News(album: id, large: large)) }
        busy[me, default: 0] += 1
        Task {
            let i = await large ? Cover.large(a.songs[0].url) : Cover.of(a.cover), t = i?.tiffRepresentation
            w.send(News(picture: await Task.detached { t.flatMap(Remote.jpeg) }.value, album: id, large: large))
            if let n = busy[me] { busy[me] = n - 1 }
        }
    }

    func gone(_ w: ObjectIdentifier) { has[w] = nil; busy[w] = nil }

    /// Every second, and when a phone asks.
    func tell(_ wires: [Wire<Press>]) {
        let want = wires.filter { has[ObjectIdentifier($0)] != nil }
        if let p = packed { for w in want where has[ObjectIdentifier(w)] != p.version { has[ObjectIdentifier(w)] = p.version; w.send(News(library: p.data, version: p.version)) } }
        guard !want.isEmpty, changed, !packing, let library, Date.now.timeIntervalSince(packedAt) > pause, !library.albums.isEmpty || library.folders.isEmpty else { return }   // not while it is still being opened
        packing = true; changed = false
        let all = library.parts   // a remote makes its albums of the songs by itself, by folder
        Task {
            packed = await Task.detached(priority: .utility) {
                let a = all.sorted { $0.id < $1.id }
                let (one, home) = Album.together(a), looks = Dictionary(one.map { ($0.id, $0.look) }) { a, _ in a }   // the same look for all that are one: so they are at the other end, without the small covers. None for a folder without a picture: its cover would be asked for
                return Shelved.pack(Shelf(songs: a.flatMap(\.songs), looks: Dictionary(a.compactMap { a in a.look.map { own in var l = home[a.id].flatMap { looks[$0] ?? nil } ?? own; l.small = nil; return (a.id, l) } }) { a, _ in a }))
            }.value ?? packed
            packing = false; packedAt = .now
        }
    }
}
