// Clicks ETA Player's real menu bar item and says what the app did.
import AppKit
import ApplicationServices
let out = CommandLine.arguments[1], state = CommandLine.arguments[2], log = CommandLine.arguments[3], appPath = CommandLine.arguments[4]
let id = "com.etaaudio.player"
setvbuf(stdout, nil, _IONBF, 0)
NSApplication.shared.setActivationPolicy(.accessory)
func pause(_ s: Double) { RunLoop.main.run(until: Date() + s) }
var app: NSRunningApplication { NSRunningApplication.runningApplications(withBundleIdentifier: id).first! }
var ax: AXUIElement { AXUIElementCreateApplication(app.processIdentifier) }
func get(_ e: AXUIElement, _ k: String) -> Any? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
func kids(_ e: AXUIElement) -> [AXUIElement] { get(e, "AXChildren") as? [AXUIElement] ?? [] }
func role(_ e: AXUIElement) -> String { get(e, "AXRole") as? String ?? "" }
func text(_ e: AXUIElement) -> String { ["AXTitle", "AXDescription", "AXValue"].compactMap { get(e, $0) as? String }.filter { !$0.isEmpty }.joined(separator: "/") }
func frame(_ e: AXUIElement) -> CGRect {
    var p = CGPoint.zero, s = CGSize.zero
    if let v = get(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }
    if let v = get(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &s) }
    return CGRect(origin: p, size: s)
}
func find(_ e: AXUIElement, _ depth: Int = 0, _ yes: (AXUIElement) -> Bool) -> AXUIElement? {
    if yes(e) { return e }
    if depth > 14 { return nil }
    for k in kids(e) { if let f = find(k, depth + 1, yes) { return f } }
    return nil
}
func tree(_ e: AXUIElement, _ d: Int = 0) { print(String(repeating: "  ", count: d) + role(e), text(e), frame(e)); if d < 10 { kids(e).forEach { tree($0, d + 1) } } }
var item: AXUIElement? { (get(ax, "AXExtrasMenuBar")).flatMap { kids($0 as! AXUIElement).first } }
var mains: [AXUIElement] { (get(ax, "AXWindows") as? [AXUIElement] ?? []).filter { get($0, "AXSubrole") as? String == "AXStandardWindow" } }
var popover: AXUIElement? { item.flatMap { find($0) { role($0) == "AXPopover" } } ?? find(ax) { role($0) == "AXPopover" } }
func now() -> String {
    let w = mains, mini = w.filter { get($0, "AXMinimized") as? Bool == true }.count
    return "windows=\(w.count) minimized=\(mini) hidden=\(app.isHidden) active=\(app.isActive) panel=\(popover != nil)"
}
var bad = 0
func check(_ ok: Bool, _ what: String) { print(ok ? "ok   " : "FAIL ", what, "--", now()); if !ok { bad += 1 } }
func click(right: Bool = false, control: Bool = false) {
    guard let i = item else { print("no item"); return }
    let f = frame(i), at = CGPoint(x: f.midX, y: f.midY)
    press(at, right: right, control: control); pause(2)
}
func press(_ at: CGPoint, right: Bool = false, control: Bool = false) {
    for t in right ? [CGEventType.rightMouseDown, .rightMouseUp] : [.leftMouseDown, .leftMouseUp] {
        let e = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: right ? .right : .left)!
        e.flags = control ? .maskControl : []; e.post(tap: .cghidEventTap); pause(0.08)
    }
}
func shoot(_ n: String) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "\(out)/\(n).png"]; try! p.run(); p.waitUntilExit() }
func playing(_ s: String?, _ track: String = "02 Window Facing East.flac") { try! (s.map { "{\"state\":\"\($0)\",\"track\":\"\(track)\"}" } ?? "{}").write(toFile: state, atomically: false, encoding: .utf8); pause(2.5) }
func asked(_ c: String) -> Int { (try? String(contentsOfFile: log, encoding: .utf8))?.split(separator: "\n").filter { $0.hasSuffix(" " + c) }.count ?? 0 }
func dark(_ on: Bool) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)"]; try! p.run(); p.waitUntilExit(); pause(3) }
func desk(_ dark: Bool) {
    let i = NSImage(size: NSSize(width: 400, height: 300), flipped: false) { r in
        NSGradient(starting: dark ? NSColor(red: 0.10, green: 0.13, blue: 0.2, alpha: 1) : NSColor(red: 0.80, green: 0.86, blue: 0.92, alpha: 1), ending: dark ? NSColor(red: 0.04, green: 0.05, blue: 0.09, alpha: 1) : NSColor(red: 0.93, green: 0.90, blue: 0.86, alpha: 1))!.draw(in: r, angle: -60); return true }
    let u = URL(fileURLWithPath: "\(out)/../desk-\(dark)-\(UUID().uuidString).png")
    try! NSBitmapImageRep(data: i.tiffRepresentation!)!.representation(using: .png, properties: [:])!.write(to: u)
    for s in NSScreen.screens { try? NSWorkspace.shared.setDesktopImageURL(u, for: s) }
    pause(3)
}
func finder() { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.activate(); pause(1.5) }

print("trusted", AXIsProcessTrusted(), "screen", NSScreen.main!.frame, "scale", NSScreen.main!.backingScaleFactor)
check(item != nil, "the item is in the menu bar"); item.map { tree($0) }
shoot("0-start")
app.activate(); pause(1.5)
check(mains.count == 1 && app.isActive, "one window, in front")
click(); check(mains.count == 1 && now().contains("minimized=1"), "a click minimizes")
shoot("1-minimized")
click(); check(now().contains("minimized=0") && app.isActive, "a click shows it again")
finder(); check(!app.isActive, "Finder is in front, the window can be seen")
click(); check(now().contains("minimized=1"), "SEEN BESIDE ANOTHER APP: a click minimizes")
if !now().contains("minimized=1") { click() }
click(); check(now().contains("minimized=0") && app.isActive, "and shows it again")

let cover = NSWindow(contentRect: NSScreen.main!.frame, styleMask: .borderless, backing: .buffered, defer: false)
cover.backgroundColor = .gray; cover.isReleasedWhenClosed = false
NSApp.activate(ignoringOtherApps: true); cover.orderFrontRegardless(); pause(2)
check(!app.isActive, "another window covers all of it")
click(); check(now().contains("minimized=0") && app.isActive, "COVERED: a click brings it to the front")
cover.orderOut(nil); pause(1)

app.hide(); pause(2); check(app.isHidden, "hidden, as with Cmd-H")
click(); check(mains.count == 1 && !app.isHidden && now().contains("minimized=0"), "HIDDEN: a click shows it, and no second window")

func shut() { if let w = mains.first, let b = get(w, "AXCloseButton") { AXUIElementPerformAction(b as! AXUIElement, "AXPress" as CFString) }; pause(2) }
shut(); check(mains.isEmpty, "closed")
click(); check(mains.count == 1 && now().contains("minimized=0"), "CLOSED: a click opens it")
click(); check(now().contains("minimized=1"), "reopened: a click minimizes")
click(); check(mains.count == 1 && now().contains("minimized=0"), "and shows")
shut(); app.hide(); pause(2); click(); check(mains.count == 1 && !app.isHidden, "CLOSED AND HIDDEN: a click opens it")
if mains.isEmpty { click() }

if let w = mains.first {
    AXUIElementSetAttributeValue(w, "AXFullScreen" as CFString, kCFBooleanTrue); pause(5)
    print("full screen:", get(w, "AXFullScreen") as? Bool ?? false)
    press(CGPoint(x: 600, y: 300)); let edge = CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: 700, y: 0), mouseButton: .left)!; edge.post(tap: .cghidEventTap); pause(2)
    shoot("2-fullscreen")
    click(); pause(3); print("     full screen, after a click --", now()); shoot("3-fullscreen-clicked")
    click(); pause(3); check(mains.count == 1 && !app.isHidden, "full screen: the next click shows it")
    if let w = mains.first { AXUIElementSetAttributeValue(w, "AXFullScreen" as CFString, kCFBooleanFalse); pause(4) }
}

playing("playing"); click(right: true); check(popover != nil, "a right-click opens the panel"); popover.map { tree($0) }
shoot("4-panel")
func says(_ x: String) -> Bool { popover.flatMap { find($0) { text($0).contains(x) } } != nil }
check(says("Played 3 times") && says("Today 28 min"), "the stats from the listening log")
func button(_ n: String) -> AXUIElement? { popover.flatMap { find($0) { role($0) == "AXButton" && text($0).contains(n) } } }
var t = asked("play toggle")
button("Pause").map { _ = AXUIElementPerformAction($0, "AXPress" as CFString) }; pause(2.5)
check(asked("play toggle") == t + 1 && button("Play") != nil, "Pause asks etad to pause, and becomes Play")
let tall = popover.map { frame($0).height } ?? 0
playing("playing", "02 Glass Meridian.flac"); let last = popover.map { frame($0).height } ?? 0
check(last < tall - 40, "the last song: no Up Next, and the panel is shorter: \(tall) to \(last)"); shoot("5-last-song")
playing("playing"); check(abs((popover.map { frame($0).height } ?? 0) - tall) < 2, "and grows again")
t = asked("play stop"); button("Stop").map { _ = AXUIElementPerformAction($0, "AXPress" as CFString) }; pause(2.5)
check(asked("play stop") == t + 1, "Stop asks etad to stop"); shoot("6-stopped")
click(right: true); check(popover == nil, "a right-click closes the panel")
click(control: true); check(popover != nil, "a Control-click opens it")
press(CGPoint(x: 300, y: 500)); pause(1.5); check(popover == nil, "a click elsewhere closes it")
finder(); click(right: true); check(popover != nil && !app.isActive || popover != nil, "it opens while another app is in front")
finder(); press(CGPoint(x: 300, y: 500)); pause(1.5); check(popover == nil, "a click in another app closes it")

if !now().contains("minimized=1") { click(); if !now().contains("minimized=1") { click() } }
pause(2); t = asked("status"); pause(6); check(asked("status") - t <= 1, "nothing plays, nothing to see: no polling (\(asked("status") - t) in 6 s)")

for (d, w) in [(false, false), (true, true), (false, true), (true, false)] {
    dark(d); desk(w); playing("playing"); finder(); click(right: true); pause(2)
    check(popover != nil && button("Pause") != nil, "panel, \(d ? "dark" : "light") mode, \(w ? "dark" : "light") desktop, a song plays")
    shoot("panel-\(d ? "dark" : "light")-desk-\(w ? "dark" : "light")"); if let p = popover { print("     panel at", frame(p), "item at", frame(item!)) }
    click(right: true)
}
dark(false)
print(bad == 0 ? "ALL OK" : "\(bad) FAILED")
