import AppKit

@MainActor
final class BatchWindow: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private var window: NSWindow!
    private let table = DropTable()
    private(set) var files: [URL] = []
    private var outDir: URL?
    private var running = false
    private var cancelFlag = Flag()

    let mode = NSPopUpButton(), format = NSPopUpButton(), sizeMode = NSPopUpButton(), rotate = NSPopUpButton(), effect = NSPopUpButton()
    let quality = NSSlider(value: 90, minValue: 10, maxValue: 100, target: nil, action: nil)
    let qualityLabel = NSTextField(labelWithString: "90")
    let sizeValue = NSTextField(string: "1920"), pattern = NSTextField(string: "$N"), start = NSTextField(string: "1")
    let noEnlarge = NSButton(checkboxWithTitle: T("ไม่ขยายรูปที่เล็กกว่า", "Do not enlarge smaller pictures"), target: nil, action: nil)
    let meta = NSButton(checkboxWithTitle: T("เก็บข้อมูลกล้อง/GPS", "Keep camera/GPS data"), target: nil, action: nil)
    let exact = NSButton(checkboxWithTitle: T("JPG ไม่บีบอัดใหม่ (ถ้าไม่ย่อ/ไม่ใส่เอฟเฟกต์)", "Lossless JPG (if not resized, no effect)"), target: nil, action: nil)
    private let folder = NSTextField(labelWithString: ""), example = NSTextField(labelWithString: ""), state = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private let runButton = NSButton(title: T("เริ่ม", "Start"), target: nil, action: nil)

    final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var v = false
        var isSet: Bool { lock.lock(); defer { lock.unlock() }; return v }
        func set() { lock.lock(); v = true; lock.unlock() }
    }

    func open(adding urls: [URL]) {
        if window == nil { build() }
        add(urls)
        window.makeKeyAndOrderFront(nil)
    }

    private func build() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 560),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = T("แปลงไฟล์ / เปลี่ยนชื่อหลายไฟล์", "Batch Convert / Rename")
        window.isReleasedWhenClosed = false
        window.center()

        let col = NSTableColumn(identifier: .init("f"))
        table.addTableColumn(col)
        table.headerView = nil
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = true
        table.dataSource = self
        table.delegate = self
        table.registerForDraggedTypes([.fileURL])
        table.onDelete = { [weak self] in self?.removeSelected() }
        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        func button(_ t: String, _ a: Selector) -> NSButton { NSButton(title: t, target: self, action: a) }
        let listButtons = NSStackView(views: [button(T("เพิ่มไฟล์…", "Add Files…"), #selector(addDialog)), button(T("เอาออก", "Remove"), #selector(removeSelected)), button(T("ล้าง", "Clear"), #selector(clearAll))])
        let left = NSStackView(views: [scroll, listButtons])
        left.orientation = .vertical
        left.alignment = .leading

        mode.addItems(withTitles: [T("แปลงไฟล์ (สร้างไฟล์ใหม่)", "Convert (makes new files)"), T("เปลี่ยนชื่อไฟล์เดิม", "Rename the originals")])
        format.addItems(withTitles: [T("เหมือนต้นฉบับ", "Same as original")] + OutputFormat.available.map { $0.rawValue.uppercased() })
        format.selectItem(at: 1)
        sizeMode.addItems(withTitles: [T("ขนาดเดิม", "Original size"), T("ด้านยาว (px)", "Long side (px)"), T("กว้าง (px)", "Width (px)"), T("สูง (px)", "Height (px)"), T("เปอร์เซ็นต์", "Percent")])
        rotate.addItems(withTitles: [T("ไม่หมุน", "Do not rotate"), T("หมุนขวา 90°", "Rotate right 90°"), T("หมุน 180°", "Rotate 180°"), T("หมุนซ้าย 90°", "Rotate left 90°")])
        effect.addItems(withTitles: [T("ไม่ใส่", "None")] + Effect.allCases.map(\.name))
        noEnlarge.state = .on; meta.state = .on
        for c in [mode, format, sizeMode, quality, exact, effect] as [NSControl] { c.target = self; c.action = #selector(sync) }
        for (f, w) in [(sizeValue, 70), (pattern, 200), (start, 50)] as [(NSTextField, CGFloat)] {
            f.widthAnchor.constraint(equalToConstant: w).isActive = true
            f.target = self; f.action = #selector(sync)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(sync), name: NSControl.textDidChangeNotification, object: pattern)
        NotificationCenter.default.addObserver(self, selector: #selector(sync), name: NSControl.textDidChangeNotification, object: start)
        for l in [folder, example, state] { l.lineBreakMode = .byTruncatingMiddle; l.widthAnchor.constraint(lessThanOrEqualToConstant: 330).isActive = true }
        example.textColor = .secondaryLabelColor
        quality.widthAnchor.constraint(equalToConstant: 150).isActive = true

        func line(_ v: NSView...) -> NSStackView {
            let s = NSStackView(views: v)
            s.setHuggingPriority(.required, for: .vertical)
            return s
        }
        func label(_ s: String) -> NSTextField { NSTextField(labelWithString: s) }
        let hint = label(T("$N ชื่อเดิม   $D วันที่ถ่าย   $W $H ขนาด   ### เลขลำดับ", "$N name   $D date taken   $W $H size   ### number"))
        hint.font = .systemFont(ofSize: 11); hint.textColor = .secondaryLabelColor
        let grid = NSGridView(views: [
            [label(T("งาน", "Task")), mode], [label(T("แปลงเป็น", "Convert to")), format], [label(T("คุณภาพ", "Quality")), line(quality, qualityLabel)],
            [label(""), exact], [label(T("ขนาด", "Size")), line(sizeMode, sizeValue)], [label(""), noEnlarge], [label(T("หมุน", "Rotate")), rotate], [label(T("เอฟเฟกต์", "Effect")), effect],
            [label(""), meta], [label(T("ชื่อไฟล์", "File name")), line(pattern, label(T("เริ่มที่", "Start at")), start)], [label(""), hint], [label(T("ตัวอย่าง", "Example")), example],
            [label(T("เก็บไว้ที่", "Save in")), line(button(T("เลือกโฟลเดอร์…", "Choose Folder…"), #selector(pickFolder)))], [label(""), folder]])
        grid.rowSpacing = 9
        grid.column(at: 0).xPlacement = .trailing
        grid.rowAlignment = .firstBaseline

        bar.isIndeterminate = false
        bar.isHidden = true
        runButton.target = self; runButton.action = #selector(run)
        runButton.keyEquivalent = "\r"
        let bottom = NSStackView(views: [state, bar, runButton])
        let right = NSStackView(views: [grid, NSView(), bottom])
        grid.setContentHuggingPriority(.required, for: .vertical)
        right.orientation = .vertical
        right.alignment = .trailing
        right.distribution = .fill

        let all = NSStackView(views: [left, right])
        all.alignment = .top
        all.spacing = 20
        all.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        window.contentView = all
        NSLayoutConstraint.activate([
            scroll.widthAnchor.constraint(greaterThanOrEqualToConstant: 340),
            left.heightAnchor.constraint(equalTo: all.heightAnchor, constant: -32),
            right.heightAnchor.constraint(equalTo: all.heightAnchor, constant: -32),
            right.widthAnchor.constraint(equalToConstant: 430)])
        sync()
    }

    // MARK: List

    func add(_ urls: [URL]) {
        for u in urls {
            var dir: ObjCBool = false
            FileManager.default.fileExists(atPath: u.path, isDirectory: &dir)
            if dir.boolValue { Access.remember(u) }
            let found = dir.boolValue
                ? ((try? FileManager.default.contentsOfDirectory(at: u, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? [])
                    .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                : [u]
            for f in found where Loader.isSupported(f) && !files.contains(f) { files.append(f) }
        }
        table.reloadData()
        sync()
    }
    @objc private func addDialog() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.allowsMultipleSelection = true; p.allowedContentTypes = [.image, .pdf]
        if p.runModal() == .OK { add(p.urls) }
    }
    @objc private func removeSelected() {
        guard !running else { return }
        for i in table.selectedRowIndexes.reversed() { files.remove(at: i) }
        table.reloadData(); sync()
    }
    @objc private func clearAll() { guard !running else { return }; files = []; table.reloadData(); sync() }
    @objc private func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true; p.canChooseFiles = false; p.canCreateDirectories = true
        if p.runModal() == .OK { outDir = p.url; sync() }
    }

    func numberOfRows(in t: NSTableView) -> Int { files.count }
    func tableView(_ t: NSTableView, viewFor c: NSTableColumn?, row: Int) -> NSView? {
        let l = NSTextField(labelWithString: files[row].lastPathComponent)
        l.lineBreakMode = .byTruncatingMiddle
        l.toolTip = files[row].path
        return l
    }
    func tableView(_ t: NSTableView, validateDrop i: NSDraggingInfo, proposedRow r: Int, proposedDropOperation o: NSTableView.DropOperation) -> NSDragOperation {
        t.setDropRow(-1, dropOperation: .on)
        return running ? [] : .copy
    }
    func tableView(_ t: NSTableView, acceptDrop i: NSDraggingInfo, row: Int, dropOperation: NSTableView.DropOperation) -> Bool {
        add(i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? [])
        return true
    }

    // MARK: Run

    @objc private func sync() {
        let convert = mode.indexOfSelectedItem == 0
        for c in [format, quality, sizeMode, sizeValue, noEnlarge, rotate, effect, meta, exact] as [NSControl] { c.isEnabled = convert }
        sizeValue.isEnabled = convert && sizeMode.indexOfSelectedItem > 0
        exact.isEnabled = convert && sizeMode.indexOfSelectedItem == 0 && effect.indexOfSelectedItem == 0 && (chosenFormat ?? .jpg) == .jpg
        qualityLabel.stringValue = "\(Int(quality.doubleValue))"
        folder.stringValue = !convert ? T("โฟลเดอร์เดิม", "Same folder") : outDir?.path ?? T("โฟลเดอร์เดียวกับต้นฉบับ", "Same folder as the originals")
        if !running { state.stringValue = T("\(files.count) ไฟล์", "\(plural(files.count, "file"))"); runButton.isEnabled = !files.isEmpty }
        if let u = files.first {
            let h = BatchJob.header(u)
            let ext = convert ? chosenFormat?.rawValue ?? u.pathExtension : u.pathExtension
            example.stringValue = BatchJob.expand(pattern.stringValue, url: u, number: Int(start.stringValue) ?? 1, size: h.size, date: h.date) + "." + ext
        } else { example.stringValue = "–" }
    }
    private var chosenFormat: OutputFormat? {
        let i = format.indexOfSelectedItem
        return i == 0 ? nil : OutputFormat.available[i - 1]
    }
    func job() -> BatchJob? {
        var j = BatchJob()
        j.mode = BatchJob.Mode(rawValue: mode.indexOfSelectedItem) ?? .convert
        j.files = files
        j.outputDir = outDir
        j.format = chosenFormat
        j.quality = quality.doubleValue / 100
        j.neverEnlarge = noEnlarge.state == .on
        j.rotate = rotate.indexOfSelectedItem * 90
        j.effect = effect.indexOfSelectedItem == 0 ? nil : Effect.allCases[effect.indexOfSelectedItem - 1]
        j.losslessJPEG = exact.state == .on
        j.keepMetadata = meta.state == .on
        j.pattern = pattern.stringValue.isEmpty ? "$N" : pattern.stringValue
        j.startNumber = Int(start.stringValue) ?? 1
        if j.mode == .convert, sizeMode.indexOfSelectedItem > 0 {
            guard let v = Int(sizeValue.stringValue), v > 0, v <= 60000 else { showError(T("ขนาดไม่ถูกต้อง", "That size is not valid")); return nil }
            j.resize = [.longEdge(v), .width(v), .height(v), .percent(Double(v))][sizeMode.indexOfSelectedItem - 1]
        }
        return j
    }
    @objc private func run() {
        if running { cancelFlag.set(); return }
        guard let j = job() else { return }
        if j.mode == .renameOnly || j.outputDir == nil {
            for d in Set(j.files.map { $0.deletingLastPathComponent() }).sorted(by: { $0.path < $1.path }) {
                guard Access.ensure(d, T("เลือกโฟลเดอร์ \(d.lastPathComponent) เพื่อให้เขียนไฟล์ในนั้นได้", "Choose the folder \(d.lastPathComponent) to let Chiffon write files there")) else { return }
            }
        }
        if j.mode == .renameOnly, !confirm(T("เปลี่ยนชื่อ \(files.count) ไฟล์?", "Rename \(plural(files.count, "file"))?"), T("ชื่อไฟล์เดิมจะถูกเปลี่ยน และไม่มีปุ่มย้อนกลับ\nตัวอย่าง: \(example.stringValue)", "The original files get new names. This cannot be undone.\nExample: \(example.stringValue)"), ok: T("เปลี่ยนชื่อ", "Rename")) { return }
        running = true
        let flag = Flag()
        cancelFlag = flag
        runButton.title = T("หยุด", "Stop")
        bar.isHidden = false; bar.maxValue = Double(j.files.count); bar.doubleValue = 0
        DispatchQueue.global(qos: .userInitiated).async {
            let r = j.run { i in
                DispatchQueue.main.async {
                    guard self.running else { return }
                    self.bar.doubleValue = Double(i)
                    self.state.stringValue = "\(i + 1)/\(j.files.count)"
                }
                return !flag.isSet
            }
            DispatchQueue.main.async { self.finish(j, r) }
        }
    }
    private func finish(_ j: BatchJob, _ r: BatchJob.Result) {
        running = false
        runButton.title = T("เริ่ม", "Start")
        bar.isHidden = true
        if j.mode == .renameOnly {
            let map = Dictionary(r.done.map { ($0.0, $0.1) }, uniquingKeysWith: { a, _ in a })
            files = files.map { map[$0] ?? $0 }
            table.reloadData()
        }
        sync()
        let title = (r.cancelled ? T("หยุดแล้ว ", "Stopped. ") : "") + T("สำเร็จ \(r.done.count) ไฟล์", "\(plural(r.done.count, "file")) done") + (r.failed.isEmpty ? "" : T(" ไม่สำเร็จ \(r.failed.count) ไฟล์", ", \(r.failed.count) failed"))
        let detail = r.failed.prefix(8).map { "\($0.0.lastPathComponent): \($0.1)" }.joined(separator: "\n")
        if Message.ask(title, detail, r.done.isEmpty ? [T("ตกลง", "OK")] : [T("ตกลง", "OK"), T("ดูใน Finder", "Show in Finder")]) == 1 { NSWorkspace.shared.activateFileViewerSelecting(r.done.prefix(50).map { $0.1 }) }
    }
}

final class DropTable: NSTableView {
    var onDelete: (() -> Void)?
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 51 || e.keyCode == 117 { onDelete?() } else { super.keyDown(with: e) }
    }
}
