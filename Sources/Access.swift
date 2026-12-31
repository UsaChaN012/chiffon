import AppKit

/// Folder permissions inside the App Sandbox. Opening one picture grants that file only, so the app asks for
/// its folder when it is first needed and remembers the answer with a security-scoped bookmark.
@MainActor
enum Access {
    static let sandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
    private static let key = "folders"
    private static var granted: [URL] = []

    /// Reopens the folders allowed in earlier sessions. Bookmarks to deleted folders are dropped.
    static func restore() {
        guard sandboxed else { return }
        var keep: [Data] = []
        for d in UserDefaults.standard.array(forKey: key) as? [Data] ?? [] {
            var stale = false
            guard let u = try? URL(resolvingBookmarkData: d, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &stale),
                  u.startAccessingSecurityScopedResource() else { continue }
            granted.append(u)
            keep.append(stale ? (try? bookmark(u)) ?? d : d)
        }
        UserDefaults.standard.set(keep, forKey: key)
    }
    private static func bookmark(_ u: URL) throws -> Data {
        try u.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }
    static func remember(_ dir: URL) {
        guard sandboxed, !granted.contains(where: { covers($0, dir) }), let d = try? bookmark(dir) else { return }
        granted.append(dir)
        UserDefaults.standard.set((UserDefaults.standard.array(forKey: key) as? [Data] ?? []) + [d], forKey: key)
    }
    static func covers(_ outer: URL, _ inner: URL) -> Bool {
        let a = outer.resolvingSymlinksInPath().pathComponents, b = inner.resolvingSymlinksInPath().pathComponents
        return b.starts(with: a)
    }
    static func canList(_ dir: URL) -> Bool { (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) != nil }

    /// Makes sure the app may work in `dir`, asking the user if needed.
    static func ensure(_ dir: URL, _ why: String) -> Bool {
        if canList(dir) { return true }
        guard let u = pick(dir, why) else { return false }
        guard covers(u, dir) else {
            showError(T("ต้องเลือกโฟลเดอร์ \(dir.lastPathComponent)", "Choose the folder \(dir.lastPathComponent)"), T("โฟลเดอร์ที่เลือกไม่มีรูปที่กำลังเปิดอยู่", "The folder you chose does not contain the open picture."))
            return false
        }
        remember(u)
        return canList(dir)
    }
    /// Replaceable, so tests can answer for the user.
    static var pick: (URL, String) -> URL? = { dir, why in
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.directoryURL = dir
        p.message = why + T("\nChiffon จะจำโฟลเดอร์นี้ไว้ ไม่ถามซ้ำ", "\nChiffon remembers this folder and will not ask again.")
        p.prompt = T("อนุญาต", "Allow")
        return p.runModal() == .OK ? p.url : nil
    }
}
