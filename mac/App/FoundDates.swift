// The release dates that were found, kept on this Mac until they are saved: a search of a big library takes an hour, and can go on another day. SPDX-License-Identifier: MIT
import Foundation

enum FoundDates {
    enum Asked: String, Codable { case no, busy, nothing, found, saved }
    /// What is known about an album.
    struct Find: Codable, Equatable {
        var asked = Asked.no, on = false
        var date = "", by = "", name = "", musicbrainz = "", discogs = "", look: [String] = []
        var words: [String] = []    // the artist and title to ask for, if the user corrected them
        var why = ""                // it wasn't saved, or nobody could be asked
        var tags: [String] = []     // artist, title and year in the songs, when it was asked for
        var when: Date?             // a service answered; none: nothing to keep
    }

    /// Beside the library's own file: never with the music.
    static func read(_ file: URL) -> [String: Find] {
        guard let d = try? Data(contentsOf: file), let all = try? JSONDecoder().decode([String: Find].self, from: d) else { return [:] }
        return all.mapValues { var f = $0; f.on = f.asked == .found && f.look.isEmpty; return f }   // ticked as after a search
    }
    @discardableResult static func write(_ all: [String: Find], _ file: URL) -> Bool {
        let keep = all.filter { $1.when != nil && ($1.asked == .found || $1.asked == .nothing) }.mapValues { var f = $0; f.on = false; f.why = ""; return f }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        return (try? JSONEncoder().encode(keep).write(to: file, options: .atomic)) != nil
    }
    /// Not if the songs say something else by now. What wasn't found may be there after a month.
    static func holds(_ f: Find, _ tags: [String], _ now: Date = Date()) -> Bool {
        if f.asked == .saved || f.when == nil { return true }   // of this session
        return f.tags == tags && !(f.asked == .nothing && now.timeIntervalSince(f.when!) > 30 * 86400)
    }
}
