import AppKit

/// Draws the picture and handles zoom, panning, the selection box and dropped files.
@MainActor
final class Canvas: NSView {
    enum Fit { case shrink, stretch, free }

    var image: CGImage? { didSet { preview = nil; needsDisplay = true } }
    /// Low-resolution stand-in shown while a dialog is adjusting colours.
    var preview: CGImage? { didSet { needsDisplay = true } }
    var fit = Fit.shrink
    /// Screen pixels per image pixel.
    private(set) var zoom: CGFloat = 1
    private var offset = CGPoint.zero
    /// In image pixels, origin top-left.
    var selection: CGRect? { didSet { needsDisplay = true; onChange?() } }

    var onChange: (() -> Void)?
    var onKey: ((NSEvent) -> Bool)?
    var onStep: ((Int) -> Void)?
    var onDrop: (([URL]) -> Void)?
    var onDoubleClick: (() -> Void)?
    var onCopy: (() -> Void)?
    var onPaste: (() -> Void)?
    var onUndo: (() -> Void)?
    var onRedo: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    private var backing: CGFloat { window?.backingScaleFactor ?? 2 }
    private var imageSize: CGSize { image.map { CGSize(width: $0.width, height: $0.height) } ?? .zero }
    private var scale: CGFloat { zoom / backing }

    private var imageRect: CGRect {
        let s = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: (bounds.width - s.width) / 2 + offset.x, y: (bounds.height - s.height) / 2 + offset.y,
                      width: s.width, height: s.height)
    }
    var overflows: Bool { imageRect.width > bounds.width + 1 || imageRect.height > bounds.height + 1 }

    func refit() {
        guard image != nil, bounds.width > 0, bounds.height > 0 else { return }
        if fit != .free {
            let k = min(bounds.width / imageSize.width, bounds.height / imageSize.height) * backing
            zoom = fit == .shrink ? min(1, k) : k
            offset = .zero
        }
        clamp()
        needsDisplay = true
        onChange?()
    }
    private func clamp() {
        let r = imageRect
        let mx = max(0, (r.width - bounds.width) / 2), my = max(0, (r.height - bounds.height) / 2)
        offset.x = min(mx, max(-mx, offset.x))
        offset.y = min(my, max(-my, offset.y))
    }
    func setZoom(_ z: CGFloat, at p: CGPoint? = nil) {
        guard image != nil else { return }
        let anchor = p ?? CGPoint(x: bounds.midX, y: bounds.midY), old = imageRect
        let fx = (anchor.x - old.minX) / old.width, fy = (anchor.y - old.minY) / old.height
        fit = .free
        zoom = min(40, max(0.01, z))
        let r = imageRect
        offset.x += anchor.x - (r.minX + fx * r.width)
        offset.y += anchor.y - (r.minY + fy * r.height)
        clamp()
        needsDisplay = true
        onChange?()
    }
    func pan(_ dx: CGFloat, _ dy: CGFloat) {
        offset.x += dx; offset.y += dy
        clamp()
        needsDisplay = true
    }
    override func setFrameSize(_ s: NSSize) { super.setFrameSize(s); refit() }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); refit() }

    // MARK: Drawing

    override func draw(_ dirty: NSRect) {
        let full = window?.styleMask.contains(.fullScreen) == true
        (full ? NSColor.black : NSColor.underPageBackgroundColor).setFill()
        bounds.fill()
        guard let img = preview ?? image, let c = NSGraphicsContext.current?.cgContext else {
            let p = NSMutableParagraphStyle(); p.alignment = .center
            let s = NSAttributedString(string: T("ลากรูปหรือโฟลเดอร์มาวางที่นี่\nหรือกด O เพื่อเปิดไฟล์", "Drop a picture or folder here\nor press O to open a file"), attributes: [
                .font: NSFont.systemFont(ofSize: 17), .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: p])
            s.draw(in: CGRect(x: 0, y: bounds.midY - 26, width: bounds.width, height: 60))
            return
        }
        let r = imageRect
        if Ops.hasAlpha(img) { drawChecker(r.intersection(bounds), c) }
        c.saveGState()
        c.interpolationQuality = zoom >= 3 ? .none : (inLiveResize ? .low : .high)
        c.translateBy(x: r.minX, y: r.maxY)
        c.scaleBy(x: 1, y: -1)
        c.draw(img, in: CGRect(origin: .zero, size: r.size))
        c.restoreGState()
        if let s = selection { drawSelection(viewRect(s)) }
    }
    private func drawChecker(_ r: CGRect, _ c: CGContext) {
        c.saveGState()
        c.clip(to: r)
        NSColor.white.setFill(); r.fill()
        NSColor(white: 0.85, alpha: 1).setFill()
        let n: CGFloat = 8
        var y = r.minY, row = 0
        while y < r.maxY {
            var x = r.minX + (row % 2 == 0 ? 0 : n)
            while x < r.maxX { CGRect(x: x, y: y, width: n, height: n).fill(); x += 2 * n }
            y += n; row += 1
        }
        c.restoreGState()
    }
    private func drawSelection(_ r: CGRect) {
        let shade = NSBezierPath(rect: imageRect)
        shade.append(NSBezierPath(rect: r))
        shade.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.4).setFill()
        shade.fill()
        let b = NSBezierPath(rect: r)
        NSColor.white.setStroke(); b.stroke()
        b.setLineDash([4, 4], count: 2, phase: 0)
        NSColor.black.setStroke(); b.stroke()
    }
    private func viewRect(_ s: CGRect) -> CGRect {
        let o = imageRect.origin
        return CGRect(x: o.x + s.minX * scale, y: o.y + s.minY * scale, width: s.width * scale, height: s.height * scale)
    }
    private func imagePoint(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil), r = imageRect
        return CGPoint(x: min(imageSize.width, max(0, (p.x - r.minX) / scale)).rounded(),
                       y: min(imageSize.height, max(0, (p.y - r.minY) / scale)).rounded())
    }

    // MARK: Mouse

    private enum Drag { case none, new(CGPoint), move(CGPoint, CGRect), edges(Bool, Bool, Bool, Bool, CGRect) }
    private var drag = Drag.none

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        guard image != nil else { return }
        if e.clickCount == 2 { selection = nil; drag = .none; onDoubleClick?(); return }
        let p = convert(e.locationInWindow, from: nil), ip = imagePoint(e)
        if let s = selection {
            let r = viewRect(s), t: CGFloat = 7
            if r.insetBy(dx: -t, dy: -t).contains(p) {
                let l = abs(p.x - r.minX) < t, ri = abs(p.x - r.maxX) < t, top = abs(p.y - r.minY) < t, b = abs(p.y - r.maxY) < t
                drag = l || ri || top || b ? .edges(l, ri && !l, top, b && !top, s) : .move(ip, s)
                return
            }
        }
        selection = nil
        drag = .new(ip)
    }
    override func mouseDragged(with e: NSEvent) {
        let p = imagePoint(e)
        func box(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) {
            let r = CGRect(x: min(x0, x1), y: min(y0, y1), width: abs(x1 - x0), height: abs(y1 - y0))
            selection = r.width >= 1 && r.height >= 1 ? r : nil
        }
        switch drag {
        case .none: break
        case .new(let a):
            var q = p
            if e.modifierFlags.contains(.shift) {      // Shift keeps it square
                let n = min(abs(p.x - a.x), abs(p.y - a.y))
                q = CGPoint(x: a.x + (p.x < a.x ? -n : n), y: a.y + (p.y < a.y ? -n : n))
            }
            box(a.x, a.y, q.x, q.y)
        case .move(let a, let s):
            selection = CGRect(x: min(imageSize.width - s.width, max(0, s.minX + p.x - a.x)),
                               y: min(imageSize.height - s.height, max(0, s.minY + p.y - a.y)), width: s.width, height: s.height)
        case .edges(let l, let r, let t, let b, let s):
            box(l ? p.x : s.minX, t ? p.y : s.minY, r ? p.x : s.maxX, b ? p.y : s.maxY)
        }
    }
    override func mouseUp(with e: NSEvent) { drag = .none }
    override func rightMouseDragged(with e: NSEvent) { pan(e.deltaX, e.deltaY) }
    override func otherMouseDragged(with e: NSEvent) { pan(e.deltaX, e.deltaY) }

    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) || e.modifierFlags.contains(.control) {
            setZoom(zoom * exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 0.01 : 0.1)),
                    at: convert(e.locationInWindow, from: nil))
        } else if e.hasPreciseScrollingDeltas {
            if overflows { pan(e.scrollingDeltaX, e.scrollingDeltaY) }
        } else if e.scrollingDeltaY != 0 {
            onStep?(e.scrollingDeltaY < 0 ? 1 : -1)
        }
    }
    override func magnify(with e: NSEvent) {
        setZoom(zoom * (1 + e.magnification), at: convert(e.locationInWindow, from: nil))
    }
    override func swipe(with e: NSEvent) { if e.deltaX != 0 { onStep?(e.deltaX < 0 ? 1 : -1) } }

    // MARK: Keyboard and Edit menu

    override func keyDown(with e: NSEvent) { if onKey?(e) != true { super.keyDown(with: e) } }
    @objc func copy(_ s: Any?) { onCopy?() }
    @objc func paste(_ s: Any?) { onPaste?() }
    @objc func undo(_ s: Any?) { onUndo?() }
    @objc func redo(_ s: Any?) { onRedo?() }
    override func selectAll(_ s: Any?) { if image != nil { selection = CGRect(origin: .zero, size: imageSize) } }

    // MARK: Drop

    override func draggingEntered(_ i: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ i: NSDraggingInfo) -> Bool {
        let u = i.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard !u.isEmpty else { return false }
        DispatchQueue.main.async { self.onDrop?(u) }
        return true
    }
}
