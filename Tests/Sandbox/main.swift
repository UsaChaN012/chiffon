import AppKit

// Runs inside a real sandbox. Arguments: phase, folder. Files reach it through `open`, as from Finder.
let phase = CommandLine.arguments[1], folder = URL(fileURLWithPath: CommandLine.arguments[2])
setvbuf(stdout, nil, _IOLBF, 0)
var bad = 0
func check(_ ok: Bool, _ n: String) { print(ok ? "PASS" : "FAIL", "[\(phase)]", n); if !ok { bad += 1 } }
DispatchQueue.global().asyncAfter(deadline: .now() + 20) { print("FAIL [\(phase)] timed out"); exit(2) }

@MainActor final class Delegate: NSObject, NSApplicationDelegate {
    let app = AppDelegate()
    var opened: [URL] = []
    func applicationWillFinishLaunching(_ n: Notification) {
        if phase == "file" { UserDefaults.standard.removeObject(forKey: "folders") }
        app.applicationWillFinishLaunching(n)
    }
    func application(_ a: NSApplication, open urls: [URL]) { opened = urls }
    func applicationDidFinishLaunching(_ n: Notification) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.run(); print("done [\(phase)]"); exit(bad == 0 ? 0 : 1) }
    }
    func run() {
        let v = app.viewer!, fm = FileManager.default
        check(Access.sandboxed, "really sandboxed")
        switch phase {
        case "file":
            guard let u = opened.first else { check(false, "file received"); return }
            check(!Access.canList(folder), "folder is closed at first")
            v.open([u])
            check(v.canvas.image != nil && v.locked && v.files.count == 1, "single picture opens without asking")
            var asked = 0
            Access.pick = { _, _ in asked += 1; return nil }
            v.nextFile(); v.openThumbs(); v.trash(); v.rename()
            check(asked == 4 && v.url == u && fm.fileExists(atPath: u.path), "declining the folder changes nothing (asked \(asked))")
            do {
                let d = try LosslessJPEG.turned(Data(contentsOf: u), .right).data
                try Saver.write(d, to: u)
                check(try Data(contentsOf: u) == d, "saving over the opened file works")
            } catch { check(false, "saving over the opened file: \(error)") }
            check((try? Saver.write(Data([1]), to: folder.appendingPathComponent("no.jpg"))) == nil, "other files stay protected")
        case "folder":
            guard let u = opened.first else { check(false, "folder received"); return }
            v.open([u])
            check(v.files.count == 3 && !v.locked, "folder lists its pictures")
            v.nextFile(); check(v.url?.lastPathComponent == "b.jpg", "next picture")
            var j = BatchJob(); j.files = v.files; j.format = .png; j.pattern = "$N-new"
            check(j.run { _ in true }.done.count == 3, "batch writes next to the originals")
            j.mode = .renameOnly; j.files = [folder.appendingPathComponent("c.jpg")]; j.pattern = "z"
            check(j.run { _ in true }.done.count == 1 && fm.fileExists(atPath: folder.appendingPathComponent("z.jpg").path), "renaming works")
            check((UserDefaults.standard.array(forKey: "folders") ?? []).count == 1, "permission is saved")
        default:
            check(opened.isEmpty && Access.canList(folder), "folder is still allowed after a restart")
            v.open([folder.appendingPathComponent("a.jpg")])
            check(!v.locked && v.files.count == 6, "single picture now shows its whole folder (\(v.files.count))")
            check((try? Saver.write(Data([1]), to: folder.appendingPathComponent("w.txt"))) != nil, "and can still write")
        }
    }
}
MainActor.assumeIsolated {
    let d = Delegate()
    NSApplication.shared.delegate = d
    NSApp.setActivationPolicy(.accessory)
    withExtendedLifetime(d) { NSApp.run() }
}
