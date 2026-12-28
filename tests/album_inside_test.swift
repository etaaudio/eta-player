// mac/App/AlbumInside.swift: what Album Art suggests for songs without tags. make -C mac test-app
// SPDX-License-Identifier: MIT
import Foundation

@main struct Test {
    static func main() {
        var bad = 0
        func ck(_ what: String, _ ok: Bool) { if !ok { bad += 1; print("FAIL \(what)") } }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("eta-inside-\(getpid())"); defer { try? FileManager.default.removeItem(at: dir) }
        func of(_ folder: String, _ files: [String], artist: String = "", title: String = "", shared: Bool = false) -> AlbumInside {
            let d = dir.appendingPathComponent(folder)
            for f in files {
                let u = d.appendingPathComponent(f)
                try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
                try! Data().write(to: u)
            }
            return AlbumInside.read(d.path, artist: artist, title: title, shared: shared, kinds: ["wav"])
        }
        let shakes = of("Alabama Shakes", ["Alabama Shakes - Track 1.wav", "Alabama Shakes - Track 2.wav", "Alabama Shakes - Track 10.wav", "notes.txt"])
        ck("artist and title from the names", shakes.artist == "Alabama Shakes" && shakes.title == "Alabama Shakes" && shakes.guessed)
        ck("its songs, in order", shakes.songs.map(\.name) == ["Track 1", "Track 2", "Track 10"])
        let both = of("Dawes - Live In Session", ["01 One.wav", "02 Two.wav"])
        ck("both from the folder", both.artist == "Dawes" && both.title == "Live In Session" && both.others == ["Dawes - Live In Session"])
        let year = of("1976 - A Trick of the Tail", ["01 Dance on a Volcano.wav"])
        ck("a year is no artist", year.artist == "" && year.title == "A Trick of the Tail" && year.others.isEmpty)
        ck("nor part of the title", of("2010- PaperMonkeys", ["01 a.wav"]).title == "PaperMonkeys")
        ck("a title that is a year", of("1984", ["01 a.wav"]).title == "1984" && of("1973-03-04", ["01 a.wav"]).title == "1973-03-04")
        ck("songs by several", of("Mix", ["A - x.wav", "B - y.wav"]).artist == "")
        let tags = of("Some Folder", ["A - x.wav"], artist: "Björk", title: "Post")
        ck("tags go first", tags.artist == "Björk" && tags.title == "Post" && !tags.guessed && tags.others.isEmpty)
        ck("discs", of("Box", ["CD 1/01 a.wav", "CD 2/02 b.wav"]).songs.map(\.id).map { ($0 as NSString).lastPathComponent } == ["01 a.wav", "02 b.wav"])
        ck("other albums' songs are left out", of("Loose", ["A - x.wav"], artist: "A", title: "Other", shared: true).songs.isEmpty)
        ck("an empty folder", of("None", []).title == "None")
        print(bad == 0 ? "ok   what is in an album" : "\(bad) failed"); exit(bad == 0 ? 0 : 1)
    }
}
