// what isn't the queue: the same names, on Linux
import Foundation
extension NotificationCenter { @discardableResult public func addObserver(forName n: Notification.Name?, object: Any?, queue: OperationQueue?, using: @escaping @Sendable (Notification) -> Void) -> NSObjectProtocol { NSObject() } }
import AudioToolbox
import SwiftUI
struct SoundFormat { var kind = "WAV", bits = 16, label = "", rate = 44100; init(_ d: AudioStreamBasicDescription, _ u: URL) {} }
struct SongTags { var format: SoundFormat, seconds = 0.0, channels = 2, title = "", artist = "", album = ""; init?(_ u: URL) { return nil }
    static func named(_ u: URL) -> (title: String, artist: String, album: String) { ("", "", "") }; static func clean(_ s: String) -> String { s } }
func eta_wma_open(_ b: UnsafePointer<UInt8>?, _ n: Int, _ x: Int?, _ why: inout UnsafePointer<CChar>?) -> OpaquePointer? { nil }
func eta_wma_close(_ w: OpaquePointer) {}
func dsdName(_ r: Int) -> String { "DSD" }
extension Unmanaged { static func none() {} }
struct Station: Codable, Hashable, Identifiable { var id: String, name: String, url: URL, place = "", codec = ""; mutating func real(_ id: String, _ k: Int) {}; func same(_ s: Station?) -> Bool { s == self } }
@MainActor final class Stations { static let shared = Stations(); func real(_ id: String, _ k: Int) {}; func beside(_ s: Station, _ by: Int) -> Station? { nil } }
enum Directory { static let agent = ""; static func played(_ s: Station) {} }
final class RadioStream: @unchecked Sendable { enum News: Equatable { case ready(String), kbits(Int), title(String), lost, back, over(String?) }
    init(_ u: URL, agent: String, tell: @escaping @Sendable (News) -> Void) {}; func start() {}; func stop() {}; func write(_ f: @escaping () -> Int32?) {} }
enum MetaEngine { static func signed(_ u: URL) -> Bool { true } }
final class Here: @unchecked Sendable { static let shared = Here(); struct Device: Equatable, Sendable { let id: String, name: String }
    struct State { var player: [String: Any]?, trouble = "", at = 0, volume = -1.0 }
    var device: Device? { nil }; func state() -> State { State() }; func ask(_ c: String) -> [String: Any] { [:] }; func play(_ u: [URL], start: Int) -> String? { nil }; func choose(_ d: Device?) {} }
enum Etad {
    static func ask(_ c: String) -> [String: Any] { ["ok": false] }; static func play(_ q: [(name: String, fd: Int32)], start: Int) -> String? { nil }
    static func opened(_ urls: [URL]) -> [(name: String, fd: Int32)] { sideBySide(urls) { ($0.lastPathComponent, open($0.path, O_RDONLY)) } } }
#if !NOACT
extension ProcessInfo { struct ActivityOptions { static let userInitiatedAllowingIdleSystemSleep = ActivityOptions() }
    func beginActivity(options: ActivityOptions, reason: String) -> NSObjectProtocol { print("     awake"); return NSObject() }; func endActivity(_ a: NSObjectProtocol) { print("     may rest") } }
#endif
