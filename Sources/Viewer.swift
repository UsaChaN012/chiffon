import AppKit
import ImageIO
import UniformTypeIdentifiers

@MainActor
final class Viewer: NSObject, NSWindowDelegate, NSToolbarDelegate, NSMenuItemValidation {
    enum Sort: Int { case name, date, size }

    let window: NSWindow
    let canvas = Canvas(frame: .zero)
    private let status = NSTextField(labelWithString: "")
    private let statusBar = NSView()
    private var statusHeight: NSLayoutConstraint!

    private(set) var files: [URL] = []
    private(set) var index = 0
    private(set) var url: URL?
    private var loaded: LoadedImage?
    private var page = 0
    private(set) var dirty = false { didSet { window.isDocumentEdited = dirty; refresh() } }
    private struct Step { let image: CGImage, turn: Turn? }
    private var undoStack: [Step] = [], redoStack: [Step] = []
    /// Everything done since loading, if it was only rotating and mirroring; nil after any other edit.
    private var turn: Turn? = Turn.none
    var sort = Sort(rawValue: UserDefaults.standard.integer(forKey: "sort")) ?? .name

    /// Only this one file may be read so far; its folder has not been allowed yet.
    private(set) var locked = false
    private var animation: Timer?
    private var show: Timer?
    private var showRandom = false, showLoop = true
    private var cache: [URL: LoadedImage] = [:]
    private var loadID = 0

    lazy var thumbs = ThumbsWindow(viewer: self)
    lazy var batch = BatchWindow()

    override init() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.title = "Chiffon"
        window.delegate = self
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]
        window.minSize = NSSize(width: 420, height: 300)
        window.center()
        window.setFrameAutosaveName("viewer")

        let root = NSView()
        for v in [canvas, statusBar] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(v) }
        status.translatesAutoresizingMaskIntoConstraints = false
        status.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        statusBar.addSubview(status)
        statusBar.clipsToBounds = true
        statusHeight = statusBar.heightAnchor.constraint(equalToConstant: 24)
        NSLayoutConstraint.activate([
            canvas.topAnchor.constraint(equalTo: root.topAnchor), canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor), canvas.bottomAnchor.constraint(equalTo: statusBar.topAnchor),
            statusBar.leadingAnchor.constraint(equalTo: root.leadingAnchor), statusBar.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: root.bottomAnchor), statusHeight,
            status.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 10),
            status.trailingAnchor.constraint(equalTo: statusBar.trailingAnchor, constant: -10),
            status.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor)])
        window.contentView = root

        let tb = NSToolbar(identifier: "main")
        tb.delegate = self
        tb.displayMode = .iconOnly
        window.toolbar = tb
        window.toolbarStyle = .unifiedCompact

        canvas.onChange = { [weak self] in self?.refresh() }
        canvas.onKey = { [weak self] in self?.key($0) ?? false }
        canvas.onStep = { [weak self] in self?.step($0) }
        canvas.onDrop = { [weak self] in self?.open($0) }
        canvas.onDoubleClick = { [weak self] in self?.toggleFull() }
        canvas.onCopy = { [weak self] in self?.copyImage() }
        canvas.onPaste = { [weak self] in self?.pasteImage() }
        canvas.onUndo = { [weak self] in self?.undoEdit() }
        canvas.onRedo = { [weak self] in self?.redoEdit() }
        refresh()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(canvas)
    }

    // MARK: Opening and navigation

    func open(_ urls: [URL]) {
        guard let first = urls.first, settleChanges() else { return }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir)
        if isDir.boolValue {
            Access.remember(first)
            files = list(first); index = 0
            guard !files.isEmpty else { showError("ไม่พบรูปในโฟลเดอร์นี้", first.lastPathComponent); return }
        } else if urls.count > 1 {
            files = urls.filter(Loader.isSupported); index = 0
            guard !files.isEmpty else { showError("ไฟล์ที่เลือกไม่ใช่รูปที่รองรับ"); return }
        } else {
            files = list(first.deletingLastPathComponent())
            if let i = files.firstIndex(where: { $0.standardizedFileURL.path == first.standardizedFileURL.path }) { index = i }
            else { files = [first]; index = 0 }
        }
        loadCurrent()
        window.makeKeyAndOrderFront(nil)
    }

    func list(_ dir: URL) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        let all = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: .skipsHiddenFiles)) ?? []
        let pics = all.filter(Loader.isSupported)
        switch sort {
        case .name: return pics.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        case .date:
            let d = Dictionary(uniqueKeysWithValues: pics.map { ($0, (try? $0.resourceValues(forKeys: Set(keys)))?.contentModificationDate ?? .distantPast) })
            return pics.sorted { d[$0]! < d[$1]! }
        case .size:
            let d = Dictionary(uniqueKeysWithValues: pics.map { ($0, (try? $0.resourceValues(forKeys: Set(keys)))?.fileSize ?? 0) })
            return pics.sorted { d[$0]! < d[$1]! }
        }
    }

    func go(to i: Int) {
        guard files.indices.contains(i), settleChanges() else { return }
        index = i
        loadCurrent()
    }
    /// Asks for the folder of a picture that was opened on its own. Returns false if the user declines.
    private func unlock() -> Bool {
        guard locked, let u = url else { return true }
        let dir = u.deletingLastPathComponent()
        guard Access.ensure(dir, "เลือกโฟลเดอร์ \(dir.lastPathComponent) เพื่อดูรูปอื่นในโฟลเดอร์เดียวกัน") else { return false }
        locked = false
        files = list(dir)
        index = files.firstIndex { $0.standardizedFileURL.path == u.standardizedFileURL.path } ?? 0
        if files.isEmpty { files = [u] }
        refresh()
        return true
    }
    /// Renaming, moving and creating files needs the whole folder.
    private func canChangeFolder(_ u: URL) -> Bool {
        let dir = u.deletingLastPathComponent()
        return Access.ensure(dir, "เลือกโฟลเดอร์ \(dir.lastPathComponent) เพื่อให้จัดการไฟล์ในนั้นได้")
    }
    func step(_ d: Int) {
        guard unlock(), files.count > 1 else { return }
        go(to: (index + d + files.count) % files.count)
    }

    private func loadCurrent(page p: Int = 0) {
        stopAnimation()
        undoStack = []; redoStack = []; turn = Turn.none
        canvas.selection = nil
        loadID += 1
        guard files.indices.contains(index) else { clear(); return }
        let u = files[index]
        url = u; page = p
        locked = files.count == 1 && !Access.canList(u.deletingLastPathComponent())
        do {
            let l = try (p == 0 ? cache[u] : nil) ?? Loader.load(u, page: p)
            loaded = l
            canvas.image = l.image
            if canvas.fit == .free { canvas.fit = .shrink }
            canvas.refit()
            if l.isAnimated { startAnimation(u) }
        } catch {
            loaded = nil
            canvas.image = nil
        }
        dirty = false
        if p == 0 { preload() }
        thumbs.follow(u)
    }
    private func clear() {
        url = nil; loaded = nil; locked = false; canvas.image = nil; dirty = false
    }
    /// Decodes both neighbours in the background so the next key press is instant.
    private func preload() {
        guard files.count > 1 else { cache = [:]; return }
        let near = Set([1, -1].map { files[(index + $0 + files.count) % files.count] })
        cache = cache.filter { near.contains($0.key) || $0.key == url }
        let id = loadID
        for u in near where cache[u] == nil {
            DispatchQueue.global(qos: .userInitiated).async {
                guard let l = try? Loader.load(u) else { return }
                DispatchQueue.main.async { if self.loadID == id { self.cache[u] = l } }
            }
        }
    }
    func filesChanged(select u: URL?) {
        cache = [:]
        if let u = u, let i = files.firstIndex(of: u) { index = i }
        index = min(index, max(0, files.count - 1))
        thumbs.reload()
    }

    private func startAnimation(_ u: URL) {
        let id = loadID
        DispatchQueue.global(qos: .userInitiated).async {
            guard let f = Loader.frames(u), f.count > 1 else { return }
            DispatchQueue.main.async { if self.loadID == id, !self.dirty { self.tick(f, 0) } }
        }
    }
    private func tick(_ f: [(CGImage, Double)], _ i: Int) {
        canvas.image = f[i].0
        animation = Timer.scheduledTimer(withTimeInterval: f[i].1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick(f, (i + 1) % f.count) }
        }
    }
    private func stopAnimation() { animation?.invalidate(); animation = nil }

    // MARK: Status and info

    func refresh() {
        guard let u = url ?? (canvas.image != nil ? URL(fileURLWithPath: "/รูปใหม่") : nil) else {
            window.title = "Chiffon"; status.stringValue = "ยังไม่ได้เปิดรูป"; return
        }
        window.title = u.lastPathComponent + (dirty ? " *" : "")
        guard let img = canvas.image else { status.stringValue = "เปิดไฟล์นี้ไม่ได้  |  \(index + 1)/\(files.count)"; return }
        var s = ["\(img.width) × \(img.height)", "\(Int((canvas.zoom * 100).rounded()))%"]
        if url != nil {
            s.append(locked ? "กด → เพื่อดูทั้งโฟลเดอร์" : "\(index + 1)/\(files.count)")
            if let n = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int64 {
                s.append(ByteCountFormatter.string(fromByteCount: n, countStyle: .file))
            }
        }
        if let l = loaded, l.pageCount > 1 { s.append(l.isAnimated ? "ภาพเคลื่อนไหว \(l.pageCount) เฟรม" : "หน้า \(page + 1)/\(l.pageCount)") }
        if let r = canvas.selection { s.append("เลือก \(Int(r.width)) × \(Int(r.height)) ที่ \(Int(r.minX)), \(Int(r.minY))") }
        status.stringValue = s.joined(separator: "  |  ")
    }

    @objc func showInfo() {
        guard let img = canvas.image else { return }
        let p = loaded?.properties ?? [:]
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        let gps = p[kCGImagePropertyGPSDictionary] as? [CFString: Any] ?? [:]
        var rows: [(String, String)] = []
        func add(_ k: String, _ v: Any?) { if let v = v { rows.append((k, "\(v)")) } }
        add("ไฟล์", url?.path)
        add("ชนิด", loaded?.typeName)
        add("ขนาดภาพ", "\(img.width) × \(img.height) (\(String(format: "%.1f", Double(img.width * img.height) / 1e6)) MP)")
        add("ความลึกสี", "\(img.bitsPerPixel) bit/pixel")
        add("ความละเอียด", p[kCGImagePropertyDPIWidth].map { "\($0) DPI" })
        add("โปรไฟล์สี", p[kCGImagePropertyProfileName])
        if let u = url, let a = try? FileManager.default.attributesOfItem(atPath: u.path) {
            add("ขนาดไฟล์", (a[.size] as? Int64).map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) })
            add("แก้ไขล่าสุด", (a[.modificationDate] as? Date)?.formatted(date: .abbreviated, time: .shortened))
        }
        add("ถ่ายเมื่อ", exif[kCGImagePropertyExifDateTimeOriginal])
        add("กล้อง", [tiff[kCGImagePropertyTIFFMake], tiff[kCGImagePropertyTIFFModel]].compactMap { $0 as? String }.joined(separator: " ").nonEmpty)
        add("เลนส์", exif[kCGImagePropertyExifLensModel])
        add("รูรับแสง", (exif[kCGImagePropertyExifFNumber] as? Double).map { "f/\($0)" })
        add("ความเร็วชัตเตอร์", (exif[kCGImagePropertyExifExposureTime] as? Double).map { $0 > 0 && $0 < 1 ? "1/\(Int((1 / $0).rounded())) วินาที" : "\($0) วินาที" })
        add("ISO", (exif[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first)
        add("ทางยาวโฟกัส", exif[kCGImagePropertyExifFocalLength].map { "\($0) มม." })
        if let la = gps[kCGImagePropertyGPSLatitude] as? Double, let lo = gps[kCGImagePropertyGPSLongitude] as? Double {
            let s = gps[kCGImagePropertyGPSLatitudeRef] as? String == "S" ? -1.0 : 1, w = gps[kCGImagePropertyGPSLongitudeRef] as? String == "W" ? -1.0 : 1
            add("พิกัด GPS", String(format: "%.5f, %.5f", la * s, lo * w))
        }
        let f = Form("ข้อมูลรูป")
        for (k, v) in rows {
            let t = NSTextField(wrappingLabelWithString: v)
            t.isSelectable = true
            t.preferredMaxLayoutWidth = 340
            f.row(k, t)
        }
        _ = f.run(ok: "ปิด", over: window, cancellable: false)
    }

    // MARK: Editing

    private func edit(turn t: Turn? = nil, _ f: (CGImage) throws -> CGImage?) {
        guard let old = canvas.image else { return }
        stopAnimation()
        do {
            guard let new = try f(old) else { throw AppError("แต่งรูปไม่สำเร็จ") }
            undoStack.append(Step(image: old, turn: turn))
            turn = turn.flatMap { a in t.map { a.then($0) } }
            if undoStack.count > 20 { undoStack.removeFirst() }
            redoStack = []
            put(new, sameSize: new.width == old.width && new.height == old.height)
        } catch { showError(error.localizedDescription) }
    }
    private func put(_ img: CGImage, sameSize: Bool) {
        if !sameSize { canvas.selection = nil }
        canvas.image = img
        if !sameSize, canvas.fit == .free { canvas.fit = .shrink }
        canvas.refit()
        dirty = true
    }
    @objc func undoEdit() {
        guard let p = undoStack.popLast(), let now = canvas.image else { return }
        redoStack.append(Step(image: now, turn: turn))
        turn = p.turn
        put(p.image, sameSize: p.image.width == now.width && p.image.height == now.height)
        dirty = !undoStack.isEmpty || url == nil
    }
    @objc func redoEdit() {
        guard let n = redoStack.popLast(), let now = canvas.image else { return }
        undoStack.append(Step(image: now, turn: turn))
        turn = n.turn
        put(n.image, sameSize: n.image.width == now.width && n.image.height == now.height)
    }

    @objc func rotateLeft() { edit(turn: .left) { Ops.oriented($0, .left) } }
    @objc func rotateRight() { edit(turn: .right) { Ops.oriented($0, .right) } }
    @objc func flipH() { edit(turn: .mirrorH) { Ops.oriented($0, .upMirrored) } }
    @objc func flipV() { edit(turn: .mirrorV) { Ops.oriented($0, .downMirrored) } }
    @objc func crop() {
        guard let s = canvas.selection else {
            if canvas.image != nil { showError("ยังไม่ได้เลือกพื้นที่", "ลากเมาส์บนรูปเพื่อเลือกส่วนที่ต้องการก่อน") }
            return
        }
        edit { $0.cropping(to: s) }
    }
    @objc func rotateCustom() {
        guard canvas.image != nil else { return }
        let f = Form("หมุนตามองศา")
        let a = f.field("5"), c = NSColorWell()
        c.color = .white
        c.widthAnchor.constraint(equalToConstant: 44).isActive = true
        f.row("องศา (ตามเข็ม)", a)
        f.row("สีพื้นหลัง", c)
        f.note("ใส่ค่าติดลบเพื่อหมุนทวนเข็ม")
        guard f.run(over: window), let d = Double(a.stringValue), d.isFinite else { return }
        edit { try Ops.rotate($0, degrees: d, background: c.color) }
    }
    @objc func addBorder() {
        guard canvas.image != nil else { return }
        let f = Form("เพิ่มขอบ")
        let n = f.field("20"), c = NSColorWell()
        c.color = .white
        c.widthAnchor.constraint(equalToConstant: 44).isActive = true
        f.row("ความหนา (px)", n)
        f.row("สี", c)
        guard f.run(over: window), let v = Int(n.stringValue), v > 0, v <= 20000 else { return }
        edit { try Ops.addBorder($0, v, color: c.color) }
    }
    @objc func resize() {
        guard let img = canvas.image else { return }
        let w0 = Double(img.width), h0 = Double(img.height)
        let f = Form("ปรับขนาดรูป")
        let lock = f.check("ล็อกสัดส่วน", true)
        var w: NSTextField!, h: NSTextField!, pc: NSTextField!
        w = f.field("\(img.width)") { s in
            if let v = Double(s), v > 0, lock.state == .on { h.stringValue = "\(max(1, Int((v * h0 / w0).rounded())))"; pc.stringValue = String(format: "%.0f", v / w0 * 100) }
        }
        h = f.field("\(img.height)") { s in
            if let v = Double(s), v > 0, lock.state == .on { w.stringValue = "\(max(1, Int((v * w0 / h0).rounded())))"; pc.stringValue = String(format: "%.0f", v / h0 * 100) }
        }
        pc = f.field("100") { s in
            if let v = Double(s), v > 0, v < 10000 {
                w.stringValue = "\(max(1, Int((w0 * v / 100).rounded())))"; h.stringValue = "\(max(1, Int((h0 * v / 100).rounded())))"
            }
        }
        f.row("กว้าง (px)", w)
        f.row("สูง (px)", h)
        f.row("เปอร์เซ็นต์", pc)
        f.row("", lock)
        f.note("ขนาดเดิม \(img.width) × \(img.height)")
        guard f.run(over: window) else { return }
        guard let nw = Int(w.stringValue), let nh = Int(h.stringValue), nw > 0, nh > 0 else { showError("ขนาดไม่ถูกต้อง"); return }
        edit { img in
            guard let r = Ops.resize(img, (nw, nh)) else { throw AppError("ขนาด \(nw) × \(nh) ใหญ่เกินไป") }
            return r
        }
    }
    @objc func adjustColors() {
        guard let img = canvas.image else { return }
        stopAnimation()
        let sel = canvas.selection
        let k = min(1, 1400 / Double(max(img.width, img.height)))
        let small = k < 1 ? Ops.resize(img, ResizeSpec.percent(k * 100).target(img.width, img.height)) ?? img : img
        let sx = CGFloat(small.width) / CGFloat(img.width), sy = CGFloat(small.height) / CGFloat(img.height)
        let smallSel = sel.map { CGRect(x: $0.minX * sx, y: $0.minY * sy, width: $0.width * sx, height: $0.height * sy) }
        let f = Form("ปรับสี")
        var s: [NSSlider] = []
        func value() -> Adjustments {
            Adjustments(brightness: s[0].doubleValue, contrast: s[1].doubleValue, saturation: s[2].doubleValue,
                        gamma: s[3].doubleValue, warmth: s[4].doubleValue)
        }
        let live = { [canvas] in canvas.preview = Ops.adjust(small, value(), in: smallSel) }
        for (name, v, lo, hi) in [("ความสว่าง", 0.0, -0.5, 0.5), ("คอนทราสต์", 1, 0.5, 1.5), ("ความอิ่มสี", 1, 0, 2),
                                  ("แกมมา", 1, 0.3, 1.7), ("โทนอุ่น/เย็น", 0, -100, 100)] {
            let x = f.slider(v, lo, hi, changed: live)
            s.append(x)
            f.row(name, x)
        }
        let ok = f.run(over: window, aside: true)
        canvas.preview = nil
        if ok { edit { Ops.adjust($0, value(), in: sel) } }
    }
    @objc func applyEffect(_ m: NSMenuItem) {
        guard let raw = m.representedObject as? String, let e = Effect(rawValue: raw) else { return }
        let sel = canvas.selection
        edit { Ops.effect($0, e, in: sel) }
    }
    @objc func autoAdjust() { let s = canvas.selection; edit { Ops.effect($0, .auto, in: s) } }

    @objc func insertText() {
        guard let img = canvas.image else { return }
        let sel = canvas.selection
        let f = Form("ใส่ข้อความ")
        let t = f.field("", width: 260)
        let size = f.field("\(max(12, img.height / 15))")
        let fonts = ["ระบบ"] + NSFontManager.shared.availableFontFamilies
        let font = f.popup(fonts)
        font.widthAnchor.constraint(equalToConstant: 200).isActive = true
        let bold = f.check("ตัวหนา", true), shadow = f.check("เงา", true)
        let color = NSColorWell()
        color.color = .white
        color.widthAnchor.constraint(equalToConstant: 44).isActive = true
        let spots = ["ซ้ายบน", "กลางบน", "ขวาบน", "กึ่งกลาง", "ซ้ายล่าง", "กลางล่าง", "ขวาล่าง"]
        let pos = f.popup((sel != nil ? ["ในกรอบที่เลือก"] : []) + spots, sel != nil ? 0 : 6)
        f.row("ข้อความ", t)
        f.row("ฟอนต์", font)
        f.row("ขนาด (px)", size, bold, shadow)
        f.row("สี", color)
        f.row("ตำแหน่ง", pos)
        guard f.run(over: window), !t.stringValue.isEmpty, let pt = Double(size.stringValue), pt >= 1, pt <= 10000 else { return }
        var ft = font.indexOfSelectedItem == 0 ? NSFont.systemFont(ofSize: pt) : NSFont(name: fonts[font.indexOfSelectedItem], size: pt)
            ?? NSFontManager.shared.font(withFamily: fonts[font.indexOfSelectedItem], traits: [], weight: 5, size: pt) ?? .systemFont(ofSize: pt)
        if bold.state == .on { ft = NSFontManager.shared.convert(ft, toHaveTrait: .boldFontMask) }
        let where_ = pos.titleOfSelectedItem ?? ""
        edit { i in
            let W = CGFloat(i.width), H = CGFloat(i.height), m = min(W, H) * 0.03
            return try Ops.drawText(i, t.stringValue, font: ft, color: color.color, shadow: shadow.state == .on) { s in
                if let r = sel, where_ == "ในกรอบที่เลือก" { return r.origin }
                let x = where_.hasPrefix("ซ้าย") ? m : where_.hasPrefix("ขวา") ? W - s.width - m : (W - s.width) / 2
                let y = where_.hasSuffix("บน") ? m : where_.hasSuffix("ล่าง") ? H - s.height - m : (H - s.height) / 2
                return CGPoint(x: x, y: y)
            }
        }
    }

    // MARK: Clipboard and capture

    @objc func copyImage() {
        guard let img = canvas.image else { return }
        let part = canvas.selection.flatMap { img.cropping(to: $0) } ?? img
        let rep = NSBitmapImageRep(cgImage: part)
        let pb = NSPasteboard.general
        pb.clearContents()
        if let d = rep.representation(using: .png, properties: [:]) { pb.setData(d, forType: .png) }
        if let d = rep.tiffRepresentation { pb.setData(d, forType: .tiff) }
    }
    @objc func pasteImage() {
        let pb = NSPasteboard.general
        if let u = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !u.isEmpty { open(u); return }
        guard let d = pb.data(forType: .png) ?? pb.data(forType: .tiff), let cg = NSBitmapImageRep(data: d)?.cgImage else { NSSound.beep(); return }
        showUnsaved(cg)
    }
    /// Shows a picture that has no file yet.
    private func showUnsaved(_ cg: CGImage) {
        guard settleChanges() else { return }
        stopAnimation()
        loadID += 1
        undoStack = []; redoStack = []; turn = Turn.none; files = []; index = 0; url = nil; loaded = nil; page = 0; locked = false
        canvas.selection = nil
        canvas.fit = .shrink
        canvas.image = cg
        canvas.refit()
        dirty = true
    }
    @objc func captureArea() { capture(area: true) }
    @objc func captureScreen() { capture(area: false) }
    private func capture(area: Bool) {
        guard settleChanges() else { return }
        guard Capture.allowed() else {
            showError("ยังไม่ได้รับอนุญาตให้จับหน้าจอ", "เปิดให้ Chiffon ที่ System Settings → Privacy & Security → Screen & System Audio Recording แล้วเปิดแอปใหม่")
            return
        }
        Task {
            do {
                let (img, screen) = try await Capture.screen()
                let part = area ? await Capture.choose(img, on: screen) : img
                window.makeKeyAndOrderFront(nil)
                if let p = part { showUnsaved(p) }
            } catch { showError("จับหน้าจอไม่ได้", error.localizedDescription) }
        }
    }

    // MARK: Saving and file actions

    /// Asks about unsaved edits. Returns false if the user wants to stay.
    func settleChanges() -> Bool {
        guard dirty else { return true }
        stopShow()
        switch Message.ask("บันทึกการแก้ไขก่อนไหม", "ถ้าไม่บันทึก สิ่งที่แก้ใน \(url?.lastPathComponent ?? "รูปใหม่") จะหายไป",
                           ["บันทึกเป็น…", "ยกเลิก", "ไม่บันทึก"]) {
        case 0: return saveAsDialog()
        case 2: dirty = false; return true
        default: return false
        }
    }
    @objc func save() {
        guard let img = canvas.image else { return }
        guard let u = url, let f = OutputFormat.from(u.pathExtension) else { _ = saveAsDialog(); return }
        guard dirty else { return }
        var warn = "ไฟล์ต้นฉบับจะถูกแทนที่ และย้อนกลับไม่ได้"
        if let n = loaded?.pageCount, n > 1 { warn += "\nไฟล์นี้มี \(n) เฟรม/หน้า แต่จะเหลือเฉพาะหน้าที่เห็นอยู่" }
        var exact: Data?
        if canSaveLossless, let t = turn {
            do {
                exact = try LosslessJPEG.turned(Data(contentsOf: u), t).data
                warn = "แค่หมุนหรือกลับด้าน จึงบันทึกแบบไม่เสียคุณภาพ"
            } catch { warn += "\nต้องบีบอัดใหม่ เพราะ\(error.localizedDescription)" }
        }
        guard confirm("บันทึกทับ \(u.lastPathComponent)?", warn, ok: "บันทึกทับ") else { return }
        do {
            if let d = exact { try Saver.write(d, to: u) }
            else { try Saver.save(img, to: u, format: f, quality: 0.95, properties: loaded?.properties ?? [:]) }
            cache[u] = nil
            loadCurrent()
            thumbs.reload()
        } catch { showError(error.localizedDescription) }
    }
    private var canSaveLossless: Bool { url.map(LosslessJPEG.isJPEG) == true && turn != nil }

    @objc func lossless() {
        guard let u = url, LosslessJPEG.isJPEG(u) else { showError("ใช้ได้เฉพาะไฟล์ JPG"); return }
        guard !dirty else { showError("มีการแก้ไขที่ยังไม่ได้บันทึก", "บันทึกหรือย้อนกลับ (⌘Z) ก่อน"); return }
        let sel = canvas.selection
        let turns: [(String, Turn)] = [("หมุนขวา 90°", .right), ("หมุนซ้าย 90°", .left), ("หมุน 180°", .half), ("กลับซ้ายขวา", .mirrorH), ("กลับบนล่าง", .mirrorV)]
        let f = Form("แก้ JPG แบบไม่เสียคุณภาพ")
        let what = f.popup((sel == nil ? [] : ["ครอปตามกรอบที่เลือก"]) + turns.map(\.0))
        let dest = f.popup(["สร้างไฟล์ใหม่", "บันทึกทับไฟล์เดิม"])
        f.row("ทำอะไร", what)
        f.row("บันทึก", dest)
        f.note(sel == nil ? "ถ้าจะครอป ให้ลากกรอบบนรูปก่อน" : "กรอบครอปอาจกว้างขึ้นไม่เกิน 15 px ในสองด้าน เพื่อให้ตรงกับบล็อกของ JPG")
        guard f.run(over: window) else { return }
        do {
            let src = try Data(contentsOf: u), i = what.indexOfSelectedItem
            let out: Data
            if let r = sel, i == 0 { out = try LosslessJPEG.cropped(src, r) }
            else { out = try LosslessJPEG.turned(src, turns[i - (sel == nil ? 0 : 1)].1).data }
            var to = u
            if dest.indexOfSelectedItem == 0, !canChangeFolder(u) { return }
            if dest.indexOfSelectedItem == 0 { to = Saver.uniqueURL(u) }
            else if sel != nil, i == 0, !confirm("บันทึกทับ \(u.lastPathComponent)?", "ส่วนที่อยู่นอกกรอบจะหายไป และย้อนกลับไม่ได้", ok: "บันทึกทับ") { return }
            try Saver.write(out, to: to)
            showSaved(to)
        } catch { showError("ทำแบบไม่เสียคุณภาพไม่ได้", error.localizedDescription) }
    }
    private func showSaved(_ out: URL) {
        files = list(out.deletingLastPathComponent())
        if files.isEmpty { files = [out] }
        index = files.firstIndex { $0.standardizedFileURL.path == out.standardizedFileURL.path } ?? 0
        cache = [:]
        loadCurrent()
        thumbs.reload()
    }
    @objc func saveAs() { _ = saveAsDialog() }

    private func saveAsDialog() -> Bool {
        guard let img = canvas.image else { return false }
        let formats = OutputFormat.available
        let p = NSSavePanel()
        let start = url.flatMap { OutputFormat.from($0.pathExtension) } ?? .png
        let form = SaveOptions(formats: formats, start: start, panel: p, lossless: canSaveLossless)
        p.accessoryView = form.view
        p.directoryURL = url?.deletingLastPathComponent()
        p.nameFieldStringValue = (url?.deletingPathExtension().lastPathComponent ?? "รูปใหม่") + "." + start.rawValue
        form.sync()
        guard p.runModal() == .OK, let out = p.url else { return false }
        do {
            if form.isLossless, let u = url, let t = turn {
                try Saver.write(LosslessJPEG.turned(Data(contentsOf: u), t, stripMetadata: form.meta.state == .off).data, to: out)
            } else { try Saver.save(img, to: out, format: form.format, quality: form.slider.doubleValue / 100,
                           properties: loaded?.properties ?? [:], keepMetadata: form.meta.state == .on) }
            dirty = false
            showSaved(out)
            return true
        } catch { showError(error.localizedDescription); return false }
    }

    @objc func trash() {
        guard let u = url, canChangeFolder(u) else { return }
        guard confirm("ย้าย \(u.lastPathComponent) ไปถังขยะ?", "กู้คืนได้จากถังขยะ", ok: "ย้ายไปถังขยะ") else { return }
        do {
            try FileManager.default.trashItem(at: u, resultingItemURL: nil)
            removeCurrent()
        } catch { showError("ลบไม่ได้", error.localizedDescription) }
    }
    private func removeCurrent() {
        dirty = false
        files.remove(at: index)
        filesChanged(select: nil)
        loadCurrent()
    }
    @objc func rename() {
        guard let u = url, settleChanges(), canChangeFolder(u) else { return }
        let f = Form("เปลี่ยนชื่อไฟล์")
        let t = f.field(u.deletingPathExtension().lastPathComponent, width: 280)
        f.row("ชื่อใหม่", t, NSTextField(labelWithString: "." + u.pathExtension))
        guard f.run(over: window) else { return }
        let name = t.stringValue.replacingOccurrences(of: "/", with: "-")
        guard !name.isEmpty, !name.hasPrefix(".") else { showError("ชื่อไม่ถูกต้อง"); return }
        let to = u.deletingLastPathComponent().appendingPathComponent(name).appendingPathExtension(u.pathExtension)
        guard to.path != u.path else { return }
        do {
            try FileManager.default.moveItem(at: u, to: to)
            files[index] = to
            filesChanged(select: to)
            loadCurrent()
        } catch { showError("เปลี่ยนชื่อไม่ได้", error.localizedDescription) }
    }
    @objc func copyTo() { transfer(move: false) }
    @objc func moveTo() { transfer(move: true) }
    private func transfer(move: Bool) {
        guard let u = url, settleChanges(), !move || canChangeFolder(u) else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        p.prompt = move ? "ย้ายมาที่นี่" : "คัดลอกมาที่นี่"
        guard p.runModal() == .OK, let dir = p.url else { return }
        if move, dir.standardizedFileURL.path == u.deletingLastPathComponent().standardizedFileURL.path { return }
        let to = Saver.uniqueURL(dir.appendingPathComponent(u.lastPathComponent))
        do {
            if move { try FileManager.default.moveItem(at: u, to: to); removeCurrent() }
            else { try FileManager.default.copyItem(at: u, to: to) }
        } catch { showError(move ? "ย้ายไม่ได้" : "คัดลอกไม่ได้", error.localizedDescription) }
    }
    @objc func openDialog() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.allowsMultipleSelection = true
        p.allowedContentTypes = [.image, .pdf]
        if p.runModal() == .OK { open(p.urls) }
    }
    @objc func reveal() { if let u = url { NSWorkspace.shared.activateFileViewerSelecting([u]) } }
    @objc func setWallpaper() {
        guard let u = url, let s = window.screen else { return }
        guard confirm("ตั้งรูปนี้เป็นภาพพื้นหลัง?", u.lastPathComponent, ok: "ตั้งเป็นพื้นหลัง") else { return }
        do { try NSWorkspace.shared.setDesktopImageURL(u, for: s) } catch { showError("ตั้งพื้นหลังไม่ได้", error.localizedDescription) }
    }
    @objc func printImage() {
        guard let img = canvas.image else { return }
        let info = NSPrintInfo.shared.copy() as! NSPrintInfo
        info.orientation = img.width > img.height ? .landscape : .portrait
        info.horizontalPagination = .fit
        info.verticalPagination = .fit
        info.isHorizontallyCentered = true
        info.isVerticallyCentered = true
        let area = info.imageablePageBounds.size
        let k = min(area.width / CGFloat(img.width), area.height / CGFloat(img.height)) * 0.98
        let v = NSImageView(frame: NSRect(x: 0, y: 0, width: CGFloat(img.width) * k, height: CGFloat(img.height) * k))
        v.image = NSImage(cgImage: img, size: v.frame.size)
        v.imageScaling = .scaleProportionallyUpOrDown
        NSPrintOperation(view: v, printInfo: info).run()
    }
    @objc func setSort(_ m: NSMenuItem) {
        sort = Sort(rawValue: m.tag) ?? .name
        UserDefaults.standard.set(sort.rawValue, forKey: "sort")
        guard let u = url else { return }
        files = list(u.deletingLastPathComponent())
        if files.isEmpty { files = [u] }
        filesChanged(select: files.first { $0.standardizedFileURL.path == u.standardizedFileURL.path })
        refresh()
    }

    // MARK: View

    @objc func zoomIn() { canvas.setZoom(canvas.zoom * 1.25) }
    @objc func zoomOut() { canvas.setZoom(canvas.zoom / 1.25) }
    @objc func actualSize() { canvas.setZoom(1) }
    @objc func fitWindow() { canvas.fit = canvas.fit == .shrink ? .stretch : .shrink; canvas.refit() }
    @objc func toggleFull() { window.toggleFullScreen(nil) }
    @objc func nextFile() { step(1) }
    @objc func prevFile() { step(-1) }
    @objc func nextPage() { turnPage(1) }
    @objc func prevPage() { turnPage(-1) }
    private func turnPage(_ d: Int) {
        guard let l = loaded, l.pageCount > 1, !l.isAnimated, (0..<l.pageCount).contains(page + d), settleChanges() else { return }
        loadCurrent(page: page + d)
    }
    @objc func openThumbs() { if unlock() { thumbs.open() } }
    @objc func openBatch() { batch.open(adding: url.map { [$0] } ?? []) }
    func windowDidEnterFullScreen(_ n: Notification) { statusHeight.constant = 0; window.toolbar?.isVisible = false }
    func windowWillExitFullScreen(_ n: Notification) { statusHeight.constant = 24; window.toolbar?.isVisible = true; stopShow() }

    @objc func slideshow() {
        if show != nil { stopShow(); return }
        guard unlock() else { return }
        guard files.count > 1 else { showError("ต้องมีรูปอย่างน้อย 2 รูปในโฟลเดอร์"); return }
        guard settleChanges() else { return }
        let f = Form("สไลด์โชว์")
        let s = f.field("4"), r = f.check("สุ่มลำดับ", false), l = f.check("วนซ้ำ", true), full = f.check("เต็มจอ", true)
        f.row("เปลี่ยนรูปทุก (วินาที)", s)
        f.row("", r); f.row("", l); f.row("", full)
        f.note("กด Esc หรือ W เพื่อหยุด")
        guard f.run(ok: "เริ่ม", over: window), let sec = Double(s.stringValue), sec >= 0.2, sec <= 86400 else { return }
        startShow(sec, random: r.state == .on, loop: l.state == .on)
        if full.state == .on, !window.styleMask.contains(.fullScreen) { toggleFull() }
    }
    func startShow(_ sec: Double, random: Bool, loop: Bool) {
        showRandom = random; showLoop = loop
        show = Timer.scheduledTimer(withTimeInterval: sec, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advanceShow() }
        }
    }
    private func advanceShow() {
        guard files.count > 1 else { stopShow(); return }
        if showRandom {
            var i = index
            while i == index { i = Int.random(in: files.indices) }
            go(to: i)
        } else if index == files.count - 1, !showLoop { stopShow() } else { step(1) }
    }
    func stopShow() { show?.invalidate(); show = nil }

    // MARK: Keyboard

    /// Uses physical key positions, so shortcuts also work while the Thai layout is active.
    func key(_ e: NSEvent) -> Bool {
        let m = e.modifierFlags.intersection([.command, .control, .option, .shift])
        if m == .shift {
            if e.keyCode == 5 { adjustColors(); return true }        // Shift+G
            if e.keyCode == 32 { autoAdjust(); return true }         // Shift+U
            if e.keyCode == 1 { effectKey(.sharpen); return true }   // Shift+S
            if e.keyCode == 38 { lossless(); return true }          // Shift+J
            if e.keyCode == 24 { zoomIn(); return true }
            return false
        }
        guard m.isEmpty else { return false }
        switch e.keyCode {
        case 49: step(1)
        case 51: step(-1)
        case 124: canvas.overflows ? canvas.pan(-80, 0) : step(1)
        case 123: canvas.overflows ? canvas.pan(80, 0) : step(-1)
        case 125: canvas.overflows ? canvas.pan(0, -80) : step(1)
        case 126: canvas.overflows ? canvas.pan(0, 80) : step(-1)
        case 121: step(1)
        case 116: step(-1)
        case 115: go(to: 0)
        case 119: go(to: files.count - 1)
        case 36, 76: toggleFull()
        case 53: escape()
        case 117: trash()
        case 24, 69: zoomIn()
        case 27, 78: zoomOut()
        case 18: actualSize()
        case 3: fitWindow()
        case 37: rotateLeft()
        case 15: rotateRight()
        case 4: flipH()
        case 9: flipV()
        case 34: showInfo()
        case 1: saveAs()
        case 31: openDialog()
        case 17: openThumbs()
        case 11: openBatch()
        case 13: slideshow()
        case 8: captureArea()
        case 43: prevPage()
        case 47: nextPage()
        case 120: rename()
        case 98: moveTo()
        case 100: copyTo()
        default: return false
        }
        return true
    }
    private func effectKey(_ x: Effect) { let s = canvas.selection; edit { Ops.effect($0, x, in: s) } }
    private func escape() {
        if show != nil { stopShow() }
        else if canvas.selection != nil { canvas.selection = nil }
        else if window.styleMask.contains(.fullScreen) { toggleFull() }
        else { window.performClose(nil) }
    }

    // MARK: Window, menu and toolbar

    func windowShouldClose(_ s: NSWindow) -> Bool { settleChanges() }
    func windowWillClose(_ n: Notification) { stopAnimation(); stopShow(); NSApp.terminate(nil) }

    func validateMenuItem(_ m: NSMenuItem) -> Bool {
        if NSApp.modalWindow != nil { return false }
        let has = canvas.image != nil
        switch m.action {
        case #selector(setSort(_:)): m.state = m.tag == sort.rawValue ? .on : .off; return true
        case #selector(openDialog), #selector(openBatch), #selector(captureArea), #selector(captureScreen), #selector(toggleFull): return true
        case #selector(nextFile), #selector(prevFile), #selector(slideshow): return files.count > 1 || locked
        case #selector(openThumbs): return !files.isEmpty
        case #selector(trash), #selector(rename), #selector(copyTo), #selector(moveTo), #selector(reveal), #selector(setWallpaper): return url != nil
        case #selector(lossless): return url.map(LosslessJPEG.isJPEG) == true && !dirty
        case #selector(crop): return canvas.selection != nil
        case #selector(save): return has && dirty
        case #selector(nextPage), #selector(prevPage): return (loaded?.pageCount ?? 1) > 1 && loaded?.isAnimated == false
        default: return has
        }
    }

    private static let tools: [(String, String, String, Selector)] = [
        ("open", "เปิด (O)", "folder", #selector(openDialog)),
        ("thumbs", "ภาพย่อ (T)", "square.grid.2x2", #selector(openThumbs)),
        ("save", "บันทึกเป็น (S)", "square.and.arrow.down", #selector(saveAs)),
        ("trash", "ย้ายไปถังขยะ (⌘⌫)", "trash", #selector(trash)),
        ("prev", "รูปก่อนหน้า (←)", "chevron.left", #selector(prevFile)),
        ("next", "รูปถัดไป (→)", "chevron.right", #selector(nextFile)),
        ("out", "ซูมออก (−)", "minus.magnifyingglass", #selector(zoomOut)),
        ("in", "ซูมเข้า (+)", "plus.magnifyingglass", #selector(zoomIn)),
        ("left", "หมุนซ้าย (L)", "rotate.left", #selector(rotateLeft)),
        ("right", "หมุนขวา (R)", "rotate.right", #selector(rotateRight)),
        ("crop", "ครอปตามกรอบ (⌘Y)", "crop", #selector(crop)),
        ("adjust", "ปรับสี (⇧G)", "slider.horizontal.3", #selector(adjustColors)),
        ("info", "ข้อมูลรูป (I)", "info.circle", #selector(showInfo)),
        ("show", "สไลด์โชว์ (W)", "play.rectangle", #selector(slideshow)),
        ("batch", "แปลงหลายไฟล์ (B)", "square.stack.3d.down.right", #selector(openBatch))]

    func toolbarDefaultItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] {
        Self.tools.map { NSToolbarItem.Identifier($0.0) }
    }
    func toolbarAllowedItemIdentifiers(_ t: NSToolbar) -> [NSToolbarItem.Identifier] { toolbarDefaultItemIdentifiers(t) }
    func toolbar(_ t: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar f: Bool) -> NSToolbarItem? {
        guard let d = Self.tools.first(where: { $0.0 == id.rawValue }) else { return nil }
        let i = NSToolbarItem(itemIdentifier: id)
        i.label = d.1; i.toolTip = d.1
        i.image = NSImage(systemSymbolName: d.2, accessibilityDescription: d.1)
        i.isBordered = true
        i.target = self; i.action = d.3
        return i
    }
}

extension String { var nonEmpty: String? { isEmpty ? nil : self } }

/// Format, quality and metadata controls inside the save panel.
@MainActor
final class SaveOptions: NSObject {
    let view = NSStackView()
    let popup = NSPopUpButton()
    let slider = NSSlider(value: 90, minValue: 10, maxValue: 100, target: nil, action: nil)
    let meta = NSButton(checkboxWithTitle: "เก็บข้อมูลกล้อง/GPS ไว้", target: nil, action: nil)
    private let exact = NSButton(checkboxWithTitle: "ไม่บีบอัดใหม่", target: nil, action: nil)
    private let canBeExact: Bool
    var isLossless: Bool { canBeExact && format == .jpg && exact.state == .on }
    private let label = NSTextField(labelWithString: "")
    private let formats: [OutputFormat]
    private weak var panel: NSSavePanel?
    var format: OutputFormat { formats[popup.indexOfSelectedItem] }

    init(formats: [OutputFormat], start: OutputFormat, panel: NSSavePanel, lossless: Bool) {
        canBeExact = lossless
        self.formats = formats
        self.panel = panel
        super.init()
        popup.addItems(withTitles: formats.map { $0.rawValue.uppercased() })
        popup.selectItem(at: formats.firstIndex(of: start) ?? 0)
        meta.state = .on; exact.state = .on
        for c in [popup, slider, exact] as [NSControl] { c.target = self; c.action = #selector(sync) }
        slider.widthAnchor.constraint(equalToConstant: 130).isActive = true
        label.widthAnchor.constraint(equalToConstant: 80).isActive = true
        for v in (lossless ? [popup, exact, slider, label, meta] : [popup, slider, label, meta]) as [NSView] { view.addArrangedSubview(v) }
        view.edgeInsets = NSEdgeInsets(top: 12, left: 16, bottom: 12, right: 16)
        view.setFrameSize(view.fittingSize)
    }
    @objc func sync() {
        if let t = UTTypeFor(format) { panel?.allowedContentTypes = [t] }
        exact.isEnabled = format == .jpg
        slider.isEnabled = format.hasQuality && !isLossless
        label.stringValue = format.hasQuality ? "คุณภาพ \(Int(slider.doubleValue))" : "ไม่บีบทิ้ง"
        if isLossless { label.stringValue = "เท่าเดิม" }
        if format == .gif { label.stringValue = "256 สี" }
    }
}

func UTTypeFor(_ f: OutputFormat) -> UTType? { UTType(f.uti) }
