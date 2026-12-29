// mac/App/MetaEngine.swift: which file is taken as the add-on with live search. make -C mac test-app
// With a file as argument: says whether that one is, and nothing else. SPDX-License-Identifier: MIT
import Foundation

@main struct Test {
    static func main() {
        if CommandLine.arguments.count > 1 { print(MetaEngine.usable(URL(filePath: CommandLine.arguments[1])) != nil ? "taken" : "not taken"); return }
        var bad = 0
        func ck(_ what: String, _ ok: Bool) { if !ok { bad += 1; print("FAIL \(what)") } }
        let dir = FileManager.default.temporaryDirectory.appending(path: "eta-addon-\(getpid())"), exe = dir.appending(path: "eta-meta"), me = Bundle.main.executableURL!
        try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: dir) }
        func put(_ d: Data) { try? FileManager.default.removeItem(at: exe); try! d.write(to: exe); chmod(exe.path, 0o755) }
        let anyone = "identifier \"addon_test\"", word = Data("\0options-online\0".utf8)
        ck("none there", MetaEngine.usable(exe, by: anyone) == nil)
        // This test itself has the word. Its copy is signed by nobody, whoever signed the test: ETA's own key, where the Mac has that.
        func copy() {
            try? FileManager.default.removeItem(at: exe); try! FileManager.default.copyItem(at: me, to: exe)
            let p = Process(); p.executableURL = URL(filePath: "/usr/bin/codesign"); p.arguments = ["-s", "-", "-f", "-i", "addon_test", exe.path]; p.standardError = FileHandle.nullDevice
            try! p.run(); p.waitUntilExit(); ck("codesign", p.terminationStatus == 0)
        }
        copy()
        ck("has the word", withExtendedLifetime(marker) { MetaEngine.knows("options-online", exe) })
        ck("the right signature", MetaEngine.usable(exe, by: anyone) == exe)
        ck("somebody else's signature", MetaEngine.usable(exe) == nil)
        var d = try! Data(contentsOf: exe); d[d.count / 3] ^= 1; put(d)
        ck("changed after it was signed", MetaEngine.usable(exe, by: anyone) == nil)
        put(word); ck("not signed at all", MetaEngine.usable(exe, by: anyone) == nil)
        copy(); chmod(exe.path, 0o644)
        ck("can't be started", MetaEngine.usable(exe, by: anyone) == nil)
        ck("without live search", MetaEngine.usable(URL(filePath: "/bin/ls"), by: "anchor apple") == nil)
        print(bad == 0 ? "ok   the add-on" : "\(bad) failed"); exit(bad == 0 ? 0 : 1)
    }
    static let marker = "\0options-online\0"
}
