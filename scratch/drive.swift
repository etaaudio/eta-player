// Presses buttons in the real app and takes pictures. drive <folder> <step>...: a step is press:<name>, size:<w>x<h>, shot:<name>, dark, light, key:<code>, tree, wait:<s>, drag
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
func find(_ e: AXUIElement, _ d: Int = 0, _ yes: (AXUIElement) -> Bool) -> AXUIElement? { if yes(e) { return e }; if d > 22 { return nil }; for k in kids(e) { if let f = find(k, d + 1, yes) { return f } }; return nil }
func tree(_ e: AXUIElement, _ d: Int = 0) { print(String(repeating: "  ", count: d) + text(e), frame(e)); if d < 16 { kids(e).forEach { tree($0, d + 1) } } }
func named(_ n: String) -> AXUIElement? { find(ax) { !["AXWindow", "AXApplication", "AXMenuItem", "AXMenuBarItem"].contains(get($0, "AXRole") as? String ?? "") && text($0).contains(n) && frame($0).width > 0 } }
var window: AXUIElement? { (get(ax, "AXWindows") as? [AXUIElement] ?? []).max { frame($0).width < frame($1).width } }
func click(_ at: CGPoint) { for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: .left)!.post(tap: .cghidEventTap); pause(0.1) } }
func shoot(_ n: String) { let w = window.map(frame) ?? .zero; print("shot", n, w)
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture"); p.arguments = ["-x", "-R\(Int(w.minX)),\(Int(w.minY)),\(Int(w.width)),\(Int(w.height))", "\(out)/\(n).png"]; try! p.run(); p.waitUntilExit() }
func dark(_ on: Bool) { let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript"); p.arguments = ["-e", "tell application \"System Events\" to tell appearance preferences to set dark mode to \(on)"]; try! p.run(); p.waitUntilExit(); pause(2) }
print("trusted", AXIsProcessTrusted(), "screen", NSScreen.main!.frame, NSScreen.main!.backingScaleFactor)
app.activate(); pause(1)
for s in CommandLine.arguments.dropFirst(2) {
    let (k, v) = { ($0[0], $0.count > 1 ? $0[1] : "") }(s.split(separator: ":", maxSplits: 1).map(String.init))
    switch k {
    case "press": guard let e = named(v) else { print("NOT THERE:", v); continue }; let f = frame(e); click(CGPoint(x: f.midX, y: f.midY)); pause(1.2)
    case "double": guard let e = named(v) else { print("NOT THERE:", v); continue }; let f = frame(e), at = CGPoint(x: f.midX, y: f.midY)
        for n in 1...2 { for t in [CGEventType.leftMouseDown, .leftMouseUp] { let c = CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: .left)!; c.setIntegerValueField(.mouseEventClickState, value: Int64(n)); c.post(tap: .cghidEventTap); pause(0.04) } }; pause(1)
    case "size": let n = v.split(separator: "x").map { Double($0)! }; var p = CGPoint(x: 10, y: 30), z = CGSize(width: n[0], height: n[1])
        guard let w = window else { print("NO WINDOW"); continue }
        AXUIElementSetAttributeValue(w, "AXPosition" as CFString, AXValueCreate(.cgPoint, &p)!); AXUIElementSetAttributeValue(w, "AXSize" as CFString, AXValueCreate(.cgSize, &z)!); pause(1); print("size", frame(w))
    case "shot": shoot(v)
    case "dark": dark(true)
    case "light": dark(false)
    case "key": CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(v)!, keyDown: true)!.post(tap: .cghidEventTap); pause(1)
    case "tree": tree(ax)
    case "wait": pause(Double(v)!)
    default: print("?", s)
    }
}
