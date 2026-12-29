// ETA Player in the menu bar: a click minimizes the window or shows it again, a right-click opens a panel with what plays, its buttons and what comes next. SPDX-License-Identifier: MIT
import AppKit
import Combine
import SwiftUI

extension Player {
    /// The songs that follow the one that plays, in the order they will: the rest of the queue etad has, then the playlist below it, as goOn(after:) has it.
    func upNext(_ most: Int) -> [Track] {
        guard let now = starting ?? playing else { return [] }
        let queued = starting == nil ? Array(queue.drop { $0.id != now.id }.dropFirst()) : []   // until a song has started, the queue is the old one
        let end = (queued.last ?? now).id
        let below = tracks.firstIndex { $0.id == end }.map { tracks[($0 + 1)...] } ?? []
        return Array((queued + below).filter(\.playable).prefix(most))
    }
}

// MARK: - How it looks

/// What the panel tells about listening. Its source is the listening log.
struct MenuBarStats: Equatable {
    let plays: Int   // of this song
    let today: TimeInterval   // of all songs
}

@MainActor protocol MenuBarStatsSource {
    /// nil: nothing to show, as the log is paused or was cleared.
    func stats(for song: Track) -> MenuBarStats?
}

/// The listening log as the panel's source. A separate type: `ListeningLog.stats(for:)` already answers with the log's own numbers.
@MainActor final class ListeningLogStats: MenuBarStatsSource {
    static let shared = ListeningLogStats()
    func stats(for song: Track) -> MenuBarStats? {
        if song.station != nil { return nil }   // radio isn't recorded
        return ListeningLog.shared.stats(for: song, on: .now).map { MenuBarStats(plays: $0.plays, today: $0.today) }
    }
}

@MainActor final class MenuBarItem: NSObject, ObservableObject, NSPopoverDelegate {
    static let shared = MenuBarItem()
    @Published var on = UserDefaults.standard.object(forKey: "menuBar") as? Bool ?? true { didSet { UserDefaults.standard.set(on, forKey: "menuBar"); show() } }
    var stats: MenuBarStatsSource?   // none: the panel is without them
    weak var window: NSWindow? { didSet { gone = false } }   // ETA Player's own, not Tidy Up Library's
    var gone = false   // it was closed
    private var item: NSStatusItem?, panel: NSPopover?, closed = Date.distantPast, clicks: Any?
    private var glowing = false
    private var wave: NSImageView?
    private var follow: Set<AnyCancellable> = []

    /// Puts it in the menu bar, or takes it away. At launch, and when the setting changes.
    func show() {
        guard on else {
            panel?.close()
            item.map(NSStatusBar.system.removeStatusItem); item = nil; wave = nil
            return
        }
        watch()
        guard item == nil else { lit(); return }
        let i = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item = i
        guard let b = i.button else { return }
        lit()
        b.toolTip = "Click to minimize ETA Player or show its window. Right-click for its controls"
        b.setAccessibilityLabel("ETA Player")
        b.setAccessibilityCustomActions([NSAccessibilityCustomAction(name: "Show Controls") { [weak self] in self?.controls(); return true }])
        b.target = self; b.action = #selector(click)
        b.sendAction(on: [.leftMouseUp, .rightMouseUp])
    }

    @objc private func click() {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseUp || e?.type == .leftMouseUp && e?.modifierFlags.contains(.control) == true { controls() } else { toggle() }
    }

    /// While ETA Player's window can be seen, also beside another app's: minimizes it to the Dock, and the music plays on. Covered, hidden, in the Dock or closed: brings it to the front.
    func toggle() {
        panel?.close()
        if let window, window.isVisible, window.occlusionState.contains(.visible) {
            return window.styleMask.contains(.fullScreen) ? NSApp.hide(nil) : window.miniaturize(nil)   // macOS doesn't minimize a full-screen window
        }
        let hidden = NSApp.isHidden && !gone   // its window isn't visible then, but it is there
        NSApp.unhide(nil)
        guard let window, hidden || window.isVisible || window.isMiniaturized else { NSWorkspace.shared.open(Bundle.main.bundleURL); return }   // it was closed: macOS opens it again, as Show Window does
        window.deminiaturize(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func controls() {
        guard let b = item?.button, panel == nil, closed.timeIntervalSinceNow < -0.3 else { panel?.close(); return }   // the press of this very click may have closed it
        let new = NSPopover()
        new.behavior = .transient; new.delegate = self
        new.appearance = NSApp.effectiveAppearance   // else the menu bar's, which goes by the desktop picture
        let host = NSHostingController(rootView: MenuBarPanel(p: .shared, stats: stats))
        host.sizingOptions = .preferredContentSize   // it grows and shrinks with Up Next
        new.contentViewController = host
        panel = new
        new.show(relativeTo: b.bounds, of: b, preferredEdge: .minY)
        new.contentViewController?.view.window?.makeKey()
        clicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak new] _ in new?.close() }   // while another app is in front, macOS leaves it open
    }

    func popoverDidClose(_ n: Notification) {
        clicks.map(NSEvent.removeMonitor); clicks = nil
        panel = nil; closed = .now
    }

    /// The sine wave glows while DSP is on. The pentagon stays as it is.
    func glow(_ on: Bool) {
        guard on != glowing else { return }
        glowing = on
        lit()
    }

    private func lit() {
        guard let b = item?.button else { return }
        b.image = glowing ? MenuMark.pentagon : MenuMark.off
        if glowing {
            if wave == nil {
                let v = WaveMark()
                v.image = MenuMark.wave
                v.imageScaling = .scaleNone
                v.translatesAutoresizingMaskIntoConstraints = false
                b.addSubview(v)
                NSLayoutConstraint.activate([
                    v.centerXAnchor.constraint(equalTo: b.centerXAnchor),
                    v.centerYAnchor.constraint(equalTo: b.centerYAnchor),
                    v.widthAnchor.constraint(equalToConstant: 18),
                    v.heightAnchor.constraint(equalToConstant: 18),
                ])
                wave = v
            }
        } else { wave?.removeFromSuperview(); wave = nil }
    }

    private func watch() {
        guard follow.isEmpty else { return }
        let again = { [weak self] in self?.glow(Crossfeed.shared.modes(Player.shared)) }
        Crossfeed.shared.objectWillChange.receive(on: RunLoop.main).sink { _ in again() }.store(in: &follow)
        Player.shared.objectWillChange.receive(on: RunLoop.main).sink { _ in again() }.store(in: &follow)
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: RunLoop.main).sink { _ in again() }.store(in: &follow)
        glow(Crossfeed.shared.modes(Player.shared))
        lit()
    }
}

/// The orange wave over the menu bar mark. Clicks go through to the button.
private final class WaveMark: NSImageView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The setting, in the View menu and in More.
struct MenuBarToggle: View {
    @ObservedObject private var m = MenuBarItem.shared
    var body: some View { Toggle("Show in Menu Bar", isOn: $m.on) }
}

/// What a right-click opens. Its glass is the popover's own.
struct MenuBarPanel: View {
    @ObservedObject var p: Player
    let stats: MenuBarStatsSource?
    @AppStorage("albumArt") private var art = true

    var body: some View {
        let t = p.starting ?? p.shown, next = p.upNext(3), plays = p.player != nil && !p.paused
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if art { CoverView(url: t?.url, side: 56) }
                names(t?.title ?? p.player?["track"] as? String ?? "Not Playing", t?.artist ?? "").font(.body)
                HStack(spacing: 14) {
                    Button { p.message = nil; p.playPause(selected: nil) } label: {   // the last error is over
                        Label(plays ? "Pause" : "Play", systemImage: plays ? "pause.fill" : "play.fill").font(.system(size: 24)).frame(width: 26, height: 30).contentShape(Rectangle())
                    }.help("Play or pause").disabled(!p.busy && t == nil && p.tracks.isEmpty)
                    Button { p.stop() } label: { Label("Stop", systemImage: "stop.fill").font(.system(size: 18)).frame(width: 22, height: 30).contentShape(Rectangle()) }
                        .help(p.here.map { "Stop and release \($0.name)" } ?? "Stop").disabled(!p.busy)
                }.labelStyle(.iconOnly).buttonStyle(.plain)
            }
            if let m = p.message { Text(m).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }   // the window, which has the alert, may be hidden
            if !next.isEmpty {
                Divider()
                Text("Up Next").font(.caption.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
                ForEach(next) { n in
                    HStack(spacing: 10) { if art { CoverView(url: n.url, side: 30) }; names(n.title, n.artist).font(.callout) }
                }
            }
            if let t, let s = stats?.stats(for: t) {
                Divider()
                HStack {
                    Text("Played \(s.plays) time\(s.plays == 1 ? "" : "s")")
                    Spacer()
                    Text("Today \(Self.time(s.today))")
                }.font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        }.padding(16).frame(width: 320)
    }

    private func names(_ title: String, _ artist: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).fontWeight(.semibold)
            if !artist.isEmpty { Text(artist).foregroundStyle(.secondary) }
        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }

    static func time(_ s: TimeInterval) -> String {
        let m = Int(s / 60)
        return m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
    }
}
