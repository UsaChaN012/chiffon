import AppKit

@MainActor
final class ThumbsWindow: NSObject, NSCollectionViewDataSource, NSCollectionViewDelegate {
    private unowned let viewer: Viewer
    private var window: NSWindow?
    let grid = ThumbGrid()
    private let cache = NSCache<NSURL, CGImage>()
    private let queue: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .userInitiated; return q }()
    private var shown: [URL] = []

    init(viewer: Viewer) { self.viewer = viewer; super.init(); cache.countLimit = 1500 }

    func open() {
        if window == nil { build() }
        window?.makeKeyAndOrderFront(nil)
        reload()
        if let u = viewer.url { follow(u) }
        window?.makeFirstResponder(grid)
    }
    private func build() {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 820, height: 580),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.center()
        let l = NSCollectionViewFlowLayout()
        l.itemSize = NSSize(width: 150, height: 158)
        l.minimumInteritemSpacing = 8
        l.minimumLineSpacing = 8
        l.sectionInset = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        grid.collectionViewLayout = l
        grid.isSelectable = true
        grid.allowsMultipleSelection = true
        grid.register(ThumbItem.self, forItemWithIdentifier: .init("t"))
        grid.dataSource = self
        grid.delegate = self
        grid.onOpen = { [weak self] in self?.openSelected() }
        let m = NSMenu()
        for (t, a) in [(T("เปิดดู", "Open"), #selector(openSelected)), (T("ส่งไปแปลงไฟล์ / เปลี่ยนชื่อ", "Batch Convert / Rename"), #selector(toBatch)), (T("แสดงใน Finder", "Show in Finder"), #selector(reveal))] {
            m.addItem(withTitle: t, action: a, keyEquivalent: "").target = self
        }
        grid.menu = m
        let s = NSScrollView()
        s.documentView = grid
        s.hasVerticalScroller = true
        w.contentView = s
        window = w
    }
    func reload() {
        guard let w = window else { return }
        shown = viewer.files
        w.title = T("ภาพย่อ – \(viewer.url?.deletingLastPathComponent().lastPathComponent ?? "") (\(shown.count))", "Thumbnails – \(viewer.url?.deletingLastPathComponent().lastPathComponent ?? "") (\(shown.count))")
        cache.removeAllObjects()
        grid.reloadData()
        grid.layoutSubtreeIfNeeded()
    }
    func follow(_ u: URL) {
        guard let w = window, w.isVisible else { return }
        if shown != viewer.files { reload() }
        guard let i = shown.firstIndex(of: u) else { return }
        let p: Set = [IndexPath(item: i, section: 0)]
        grid.selectionIndexPaths = p
        grid.scrollToItems(at: p, scrollPosition: .nearestHorizontalEdge)
    }
    private var selected: [URL] { grid.selectionIndexPaths.map(\.item).sorted().filter(shown.indices.contains).map { shown[$0] } }
    @objc private func openSelected() {
        guard let u = selected.first, let i = viewer.files.firstIndex(of: u) else { return }
        viewer.go(to: i)
        viewer.window.makeKeyAndOrderFront(nil)
    }
    @objc private func toBatch() { viewer.batch.open(adding: selected) }
    @objc private func reveal() { if !selected.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(selected) } }

    func collectionView(_ c: NSCollectionView, numberOfItemsInSection s: Int) -> Int { shown.count }
    func collectionView(_ c: NSCollectionView, itemForRepresentedObjectAt p: IndexPath) -> NSCollectionViewItem {
        let item = c.makeItem(withIdentifier: .init("t"), for: p) as! ThumbItem
        let u = shown[p.item]
        item.url = u
        item.label.stringValue = u.lastPathComponent
        item.view.toolTip = u.lastPathComponent
        item.picture.image = nil
        if let t = cache.object(forKey: u as NSURL) { item.show(t); return item }
        queue.addOperation { [cache] in
            guard let t = Loader.thumbnail(u, size: 280) else { return }
            cache.setObject(t, forKey: u as NSURL)
            DispatchQueue.main.async { if item.url == u { item.show(t) } }
        }
        return item
    }
}

final class ThumbGrid: NSCollectionView {
    var onOpen: (() -> Void)?
    override func mouseDown(with e: NSEvent) { super.mouseDown(with: e); if e.clickCount == 2 { onOpen?() } }
    override func keyDown(with e: NSEvent) { if e.keyCode == 36 || e.keyCode == 76 { onOpen?() } else { super.keyDown(with: e) } }
    override func menu(for e: NSEvent) -> NSMenu? {
        if let p = indexPathForItem(at: convert(e.locationInWindow, from: nil)), !selectionIndexPaths.contains(p) { selectionIndexPaths = [p] }
        return super.menu(for: e)
    }
}

final class ThumbItem: NSCollectionViewItem {
    let picture = NSImageView(), label = NSTextField(labelWithString: "")
    var url: URL?
    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.cornerRadius = 8
        label.font = .systemFont(ofSize: 11)
        label.alignment = .center
        label.lineBreakMode = .byTruncatingMiddle
        for v in [picture, label] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        picture.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        picture.setContentCompressionResistancePriority(.init(1), for: .vertical)
        NSLayoutConstraint.activate([
            picture.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            picture.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            picture.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            picture.bottomAnchor.constraint(equalTo: label.topAnchor, constant: -4),
            label.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            label.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            label.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -6)])
    }
    func show(_ t: CGImage) { picture.image = NSImage(cgImage: t, size: NSSize(width: t.width / 2, height: t.height / 2)) }
    override var isSelected: Bool {
        didSet { view.layer?.backgroundColor = isSelected ? NSColor.controlAccentColor.withAlphaComponent(0.35).cgColor : nil }
    }
}
