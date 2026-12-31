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
    let noEnlarge = NSButton(checkboxWithTitle: "ไม่ขยายรูปที่เล็กกว่า", target: nil, action: nil)
    let meta = NSButton(checkboxWithTitle: "เก็บข้อมูลกล้อง/GPS", target: nil, action: nil)
    let exact = NSButton(checkboxWithTitle: "JPG ไม่บีบอัดใหม่ (ถ้าไม่ย่อ/ไม่ใส่เอฟเฟกต์)", target: nil, action: nil)
    private let folder = NSTextField(labelWithString: ""), example = NSTextField(labelWithString: ""), state = NSTextField(labelWithString: "")
    private let bar = NSProgressIndicator()
    private let runButton = NSButton(title: "เริ่ม", target: nil, action: nil)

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
        window.title = "แปลงไฟล์ / เปลี่ยนชื่อหลายไฟล์"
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
        let listButtons = NSStackView(views: [button("เพิ่มไฟล์…", #selector(addDialog)), button("เอาออก", #selector(removeSelected)), button("ล้าง", #selector(clearAll))])
        let left = NSStackView(views: [scroll, listButtons])
        left.orientation = .vertical
        left.alignment = .leading

        mode.addItems(withTitles: ["แปลงไฟล์ (สร้างไฟล์ใหม่)", "เปลี่ยนชื่อไฟล์เดิม"])
        format.addItems(withTitles: ["เหมือนต้นฉบับ"] + OutputFormat.available.map { $0.rawValue.uppercased() })
        format.selectItem(at: 1)
        sizeMode.addItems(withTitles: ["ขนาดเดิม", "ด้านยาว (px)", "กว้าง (px)", "สูง (px)", "เปอร์เซ็นต์"])
        rotate.addItems(withTitles: ["ไม่หมุน", "หมุนขวา 90°", "หมุน 180°", "หมุนซ้าย 90°"])
        effect.addItems(withTitles: ["ไม่ใส่"] + Effect.allCases.map(\.rawValue))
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
        let hint = label("$N ชื่อเดิม   $D วันที่ถ่าย   $W $H ขนาด   ### เลขลำดับ")
        hint.font = .systemFont(ofSize: 11); hint.textColor = .secondaryLabelColor
        let grid = NSGridView(views: [
            [label("งาน"), mode], [label("แปลงเป็น"), format], [label("คุณภาพ"), line(quality, qualityLabel)],
            [label(""), exact], [label("ขนาด"), line(sizeMode, sizeValue)], [label(""), noEnlarge], [label("หมุน"), rotate], [label("เอฟเฟกต์"), effect],
            [label(""), meta], [label("ชื่อไฟล์"), line(pattern, label("เริ่มที่"), start)], [label(""), hint], [label("ตัวอย่าง"), example],
            [label("เก็บไว้ที่"), line(button("เลือกโฟลเดอร์…", #selector(pickFolder)))], [label(""), folder]])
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
        folder.stringValue = !convert ? "โฟลเดอร์เดิม" : outDir?.path ?? "โฟลเดอร์เดียวกับต้นฉบับ"
        if !running { state.stringValue = "\(files.count) ไฟล์"; runButton.isEnabled = !files.isEmpty }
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
            guard let v = Int(sizeValue.stringValue), v > 0, v <= 60000 else { showError("ขนาดไม่ถูกต้อง"); return nil }
            j.resize = [.longEdge(v), .width(v), .height(v), .percent(Double(v))][sizeMode.indexOfSelectedItem - 1]
        }
        return j
    }
    @objc private func run() {
        if running { cancelFlag.set(); return }
        guard let j = job() else { return }
        if j.mode == .renameOnly || j.outputDir == nil {
            for d in Set(j.files.map { $0.deletingLastPathComponent() }).sorted(by: { $0.path < $1.path }) {
                guard Access.ensure(d, "เลือกโฟลเดอร์ \(d.lastPathComponent) เพื่อให้เขียนไฟล์ในนั้นได้") else { return }
            }
        }
        if j.mode == .renameOnly, !confirm("เปลี่ยนชื่อ \(files.count) ไฟล์?", "ชื่อไฟล์เดิมจะถูกเปลี่ยน และไม่มีปุ่มย้อนกลับ\nตัวอย่าง: \(example.stringValue)", ok: "เปลี่ยนชื่อ") { return }
        running = true
        let flag = Flag()
        cancelFlag = flag
        runButton.title = "หยุด"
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
        runButton.title = "เริ่ม"
        bar.isHidden = true
        if j.mode == .renameOnly {
            let map = Dictionary(r.done.map { ($0.0, $0.1) }, uniquingKeysWith: { a, _ in a })
            files = files.map { map[$0] ?? $0 }
            table.reloadData()
        }
        sync()
        let title = (r.cancelled ? "หยุดแล้ว " : "") + "สำเร็จ \(r.done.count) ไฟล์" + (r.failed.isEmpty ? "" : " ไม่สำเร็จ \(r.failed.count) ไฟล์")
        let detail = r.failed.prefix(8).map { "\($0.0.lastPathComponent): \($0.1)" }.joined(separator: "\n")
        if Message.ask(title, detail, r.done.isEmpty ? ["ตกลง"] : ["ตกลง", "ดูใน Finder"]) == 1 { NSWorkspace.shared.activateFileViewerSelecting(r.done.prefix(50).map { $0.1 }) }
    }
}

final class DropTable: NSTableView {
    var onDelete: (() -> Void)?
    override func keyDown(with e: NSEvent) {
        if e.keyCode == 51 || e.keyCode == 117 { onDelete?() } else { super.keyDown(with: e) }
    }
}
