// Clicks the rings in the real app and takes pictures. Temporary.
import AppKit
import ApplicationServices
let out = CommandLine.arguments[1], id = "com.etaaudio.player"
setvbuf(stdout, nil, _IONBF, 0)
NSApplication.shared.setActivationPolicy(.accessory)
func pause(_ s: Double) { RunLoop.main.run(until: Date() + s) }
var app: NSRunningApplication { NSRunningApplication.runningApplications(withBundleIdentifier: id).first! }
var ax: AXUIElement { AXUIElementCreateApplication(app.processIdentifier) }
func get(_ e: AXUIElement, _ k: String) -> Any? { var v: CFTypeRef?; return AXUIElementCopyAttributeValue(e, k as CFString, &v) == .success ? v : nil }
func kids(_ e: AXUIElement) -> [AXUIElement] { get(e, "AXChildren") as? [AXUIElement] ?? [] }
func text(_ e: AXUIElement) -> String { ["AXRole", "AXTitle", "AXDescription", "AXValue", "AXHelp"].compactMap { get(e, $0) as? String }.filter { !$0.isEmpty }.joined(separator: "/") }
func frame(_ e: AXUIElement) -> CGRect { var p = CGPoint.zero, s = CGSize.zero; if let v = get(e, "AXPosition") { AXValueGetValue(v as! AXValue, .cgPoint, &p) }; if let v = get(e, "AXSize") { AXValueGetValue(v as! AXValue, .cgSize, &s) }; return CGRect(origin: p, size: s) }
func find(_ e: AXUIElement, _ d: Int = 0, _ yes: (AXUIElement) -> Bool) -> AXUIElement? { if yes(e) { return e }; if d > 18 { return nil }; for k in kids(e) { if let f = find(k, d + 1, yes) { return f } }; return nil }
func tree(_ e: AXUIElement, _ d: Int = 0) { print(String(repeating: "  ", count: d) + text(e), frame(e)); if d < 14 { kids(e).forEach { tree($0, d + 1) } } }
func named(_ n: String) -> AXUIElement? { find(ax) { get($0, "AXRole") as? String != "AXWindow" && text($0).contains(n) && frame($0).width > 0 } }
func press(_ e: AXUIElement?) { guard let e else { print("NOT THERE"); return }; let f = frame(e), at = CGPoint(x: f.midX, y: f.midY)
    for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: .left)!.post(tap: .cghidEventTap); pause(0.1) } }
func shoot(_ n: String) { let w = (get(ax, "AXWindows") as? [AXUIElement] ?? []).map(frame).max { $0.width < $1.width } ?? .zero
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-R\(Int(w.minX)),\(Int(w.minY)),\(Int(w.width)),\(Int(w.height))", "\(out)/\(n).png"]; try! p.run(); p.waitUntilExit() }
func dark(_ on: Bool) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)"]; try! p.run(); p.waitUntilExit(); pause(3) }
print("trusted", AXIsProcessTrusted(), "scale", NSScreen.main!.backingScaleFactor)
app.activate(); pause(3); shoot("1-rings"); tree(ax)
press(named("Radio from this song")); pause(3); shoot("2-popover"); print("--- popover"); find(ax) { get($0, "AXRole") as? String == "AXPopover" }.map { tree($0) }
press(named("Shuffle library")); pause(4); shoot("3-shuffle")
CGEvent(keyboardEventSource: nil, virtualKey: 53, keyDown: true)!.post(tap: .cghidEventTap); pause(1.5)
press(named("Playlist")); pause(3); shoot("4-playlist"); print("--- playlist"); tree(ax)
press(named("Radio from this song")); pause(2); shoot("5-on")
dark(true); shoot("6-dark")
press(named("Stop Radio")); pause(2); shoot("7-stopped")
