import AppKit
import ScreenCaptureKit

/// Screenshots through ScreenCaptureKit, which works inside the App Sandbox.
@MainActor
enum Capture {
    private static var overlay: NSWindow?

    static func allowed() -> Bool { CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() }

    /// The display under the pointer, without this app's own windows.
    static func screen() async throws -> (CGImage, NSScreen) {
        guard let s = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { throw AppError(T("ไม่พบหน้าจอ", "No screen found")) }
        let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let d = content.displays.first(where: { $0.displayID == id }) else { throw AppError(T("ไม่พบหน้าจอ", "No screen found")) }
        let me = content.applications.filter { $0.processID == getpid() }
        let c = SCStreamConfiguration()
        c.width = Int(s.frame.width * s.backingScaleFactor)
        c.height = Int(s.frame.height * s.backingScaleFactor)
        c.showsCursor = false
        let f = SCContentFilter(display: d, excludingApplications: me, exceptingWindows: [])
        return (try await SCScreenshotManager.captureImage(contentFilter: f, configuration: c), s)
    }

    /// Freezes the picture on screen and lets the user drag out a part of it. nil = cancelled.
    static func choose(_ img: CGImage, on s: NSScreen) async -> CGImage? {
        await withCheckedContinuation { done in
            let w = KeyWindow(contentRect: s.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.level = .screenSaver
            w.animationBehavior = .none
            w.contentView = PickView(img) { r in
                overlay?.orderOut(nil)
                overlay = nil
                done.resume(returning: r.flatMap { img.cropping(to: $0) })
            }
            overlay = w
            w.setFrame(s.frame, display: true)
            w.makeKeyAndOrderFront(nil)
            w.makeFirstResponder(w.contentView)
        }
    }
    private final class KeyWindow: NSWindow { override var canBecomeKey: Bool { true } }
}

final class PickView: NSView {
    private let image: CGImage
    private var done: ((CGRect?) -> Void)?
    private var start = CGPoint.zero, box: CGRect?

    init(_ i: CGImage, done: @escaping (CGRect?) -> Void) { image = i; self.done = done; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    private func finish(_ r: CGRect?) { let d = done; done = nil; d?(r) }

    override func draw(_ dirty: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        c.saveGState()
        c.translateBy(x: 0, y: bounds.height); c.scaleBy(x: 1, y: -1)
        c.draw(image, in: bounds)
        c.restoreGState()
        let shade = NSBezierPath(rect: bounds)
        if let b = box { shade.append(NSBezierPath(rect: b)); shade.windingRule = .evenOdd }
        NSColor.black.withAlphaComponent(0.35).setFill(); shade.fill()
        if let b = box { NSColor.white.setStroke(); NSBezierPath(rect: b).stroke() }
    }
    override func mouseDown(with e: NSEvent) { start = convert(e.locationInWindow, from: nil); box = nil }
    override func mouseDragged(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        box = CGRect(x: min(p.x, start.x), y: min(p.y, start.y), width: abs(p.x - start.x), height: abs(p.y - start.y)).intersection(bounds)
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        guard let b = box, b.width > 3, b.height > 3 else { box = nil; needsDisplay = true; return }
        let k = CGFloat(image.width) / bounds.width
        finish(CGRect(x: b.minX * k, y: b.minY * k, width: b.width * k, height: b.height * k).integral)
    }
    override func rightMouseDown(with e: NSEvent) { finish(nil) }
    override func keyDown(with e: NSEvent) { if e.keyCode == 53 { finish(nil) } }
}
