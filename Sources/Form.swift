import AppKit

/// Small modal dialog built from labelled rows.
@MainActor
final class Form: NSObject, NSWindowDelegate {
    private let panel: NSPanel
    private let grid = NSGridView()
    private var handlers: [Handler] = []

    final class Handler: NSObject {
        let run: () -> Void
        init(_ r: @escaping () -> Void) { run = r }
        @objc func fire(_ s: Any?) { run() }
    }

    init(_ title: String) {
        panel = NSPanel(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        panel.title = title
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        grid.rowSpacing = 10
        grid.columnSpacing = 10
    }

    func row(_ label: String, _ views: NSView...) {
        let s = NSStackView(views: views)
        s.spacing = 6
        let r = grid.addRow(with: [NSTextField(labelWithString: label), s])
        if views.contains(where: { $0 is NSColorWell }) { r.rowAlignment = .none; r.yPlacement = .center }
        else { r.rowAlignment = .firstBaseline }
        grid.column(at: 0).xPlacement = .trailing
    }
    func note(_ text: String) {
        let l = NSTextField(wrappingLabelWithString: text)
        l.textColor = .secondaryLabelColor
        l.font = .systemFont(ofSize: 11)
        l.preferredMaxLayoutWidth = 280
        grid.addRow(with: [NSGridCell.emptyContentView, l])
    }
    func field(_ value: String, width: CGFloat = 80, changed: ((String) -> Void)? = nil) -> NSTextField {
        let f = ClosureField(string: value)
        f.onChange = changed
        f.delegate = f
        f.widthAnchor.constraint(equalToConstant: width).isActive = true
        return f
    }
    func check(_ title: String, _ on: Bool, changed: (() -> Void)? = nil) -> NSButton {
        let b = NSButton(checkboxWithTitle: title, target: nil, action: nil)
        b.state = on ? .on : .off
        if let c = changed { bind(b, c) }
        return b
    }
    func popup(_ items: [String], _ index: Int = 0, changed: (() -> Void)? = nil) -> NSPopUpButton {
        let p = NSPopUpButton()
        p.addItems(withTitles: items)
        p.selectItem(at: index)
        if let c = changed { bind(p, c) }
        return p
    }
    func slider(_ v: Double, _ lo: Double, _ hi: Double, changed: (() -> Void)? = nil) -> NSSlider {
        let s = NSSlider(value: v, minValue: lo, maxValue: hi, target: nil, action: nil)
        s.isContinuous = true
        s.widthAnchor.constraint(equalToConstant: 220).isActive = true
        if let c = changed { bind(s, c) }
        return s
    }
    private func bind(_ c: NSControl, _ f: @escaping () -> Void) {
        let h = Handler(f)
        handlers.append(h)
        c.target = h
        c.action = #selector(Handler.fire(_:))
    }

    /// Shows the dialog and returns true when the user confirms.
    func run(ok: String = T("ตกลง", "OK"), over parent: NSWindow?, aside: Bool = false, cancellable: Bool = true) -> Bool {
        let okB = NSButton(title: ok, target: self, action: #selector(accept))
        okB.keyEquivalent = "\r"
        let cancel = NSButton(title: T("ยกเลิก", "Cancel"), target: self, action: #selector(reject))
        cancel.keyEquivalent = "\u{1b}"
        let buttons = NSStackView(views: cancellable ? [cancel, okB] : [okB])
        if !cancellable { okB.keyEquivalent = "\u{1b}" }
        let box = NSView()
        for v in [grid, buttons] as [NSView] { v.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(v) }
        NSLayoutConstraint.activate([
            grid.topAnchor.constraint(equalTo: box.topAnchor, constant: 18),
            grid.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 20),
            grid.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -20),
            buttons.topAnchor.constraint(equalTo: grid.bottomAnchor, constant: 18),
            buttons.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -20),
            buttons.leadingAnchor.constraint(greaterThanOrEqualTo: box.leadingAnchor, constant: 20),
            buttons.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -18)])
        panel.contentView = box
        panel.setContentSize(box.fittingSize)
        if let p = parent {
            let f = p.frame, s = panel.frame.size
            var o = NSPoint(x: f.midX - s.width / 2, y: f.midY - s.height / 2)
            if aside { o = NSPoint(x: f.maxX - s.width - 24, y: f.minY + 48) }
            panel.setFrameOrigin(o)
        } else { panel.center() }
        NSColorPanel.shared.worksWhenModal = true
        let r = runDrawn(panel)
        NSColorPanel.shared.orderOut(nil)
        panel.orderOut(nil)
        return r == .OK
    }
    @objc private func accept() { panel.makeFirstResponder(nil); NSApp.stopModal(withCode: .OK) }
    @objc private func reject() { NSApp.stopModal(withCode: .cancel) }
    func windowShouldClose(_ sender: NSWindow) -> Bool { reject(); return false }
}

final class ClosureField: NSTextField, NSTextFieldDelegate {
    var onChange: ((String) -> Void)?
    func controlTextDidChange(_ n: Notification) { onChange?(stringValue) }
}

/// Finishes layout and drawing before a modal window blocks the event loop, so it never appears empty.
@MainActor
func runDrawn(_ w: NSWindow) -> NSApplication.ModalResponse {
    w.animationBehavior = .none
    w.isOpaque = true
    w.backgroundColor = .windowBackgroundColor
    w.layoutIfNeeded()
    w.makeKeyAndOrderFront(nil)
    w.displayIfNeeded()
    CATransaction.flush()
    // One more pass once the modal loop is running.
    let t = Timer(timeInterval: 0.05, repeats: false) { [weak w] _ in
        MainActor.assumeIsolated { w?.contentView?.needsDisplay = true; w?.displayIfNeeded() }
    }
    RunLoop.main.add(t, forMode: .common)
    defer { t.invalidate() }
    return NSApp.runModal(for: w)
}

/// Solid replacement for NSAlert, whose glass background could show up without its text.
@MainActor
final class Message: NSObject, NSWindowDelegate {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
    private var pressed = 0

    /// Returns the index of the pressed button. The first button answers Return, "ยกเลิก" answers Esc.
    static func ask(_ title: String, _ detail: String = "", _ buttons: [String] = [T("ตกลง", "OK")]) -> Int { Message().run(title, detail, buttons) }

    private func run(_ title: String, _ detail: String, _ buttons: [String]) -> Int {
        panel.isReleasedWhenClosed = false
        let head = NSTextField(wrappingLabelWithString: title)
        head.font = .boldSystemFont(ofSize: 14)
        let views = detail.isEmpty ? [head] : [head, NSTextField(wrappingLabelWithString: detail)]
        for v in views { v.preferredMaxLayoutWidth = 340; v.isSelectable = false }
        let text = NSStackView(views: views)
        text.orientation = .vertical
        text.alignment = .leading
        let row = NSStackView(views: buttons.enumerated().reversed().map { i, name in
            let b = NSButton(title: name, target: self, action: #selector(press(_:)))
            b.tag = i
            if i == 0 { b.keyEquivalent = "\r" } else if name == T("ยกเลิก", "Cancel") { b.keyEquivalent = "\u{1b}" }
            return b
        })
        let box = NSView()
        for v in [text, row] { v.translatesAutoresizingMaskIntoConstraints = false; box.addSubview(v) }
        NSLayoutConstraint.activate([
            box.widthAnchor.constraint(greaterThanOrEqualToConstant: 300),
            text.topAnchor.constraint(equalTo: box.topAnchor, constant: 18),
            text.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 20),
            text.trailingAnchor.constraint(lessThanOrEqualTo: box.trailingAnchor, constant: -20),
            row.topAnchor.constraint(equalTo: text.bottomAnchor, constant: 18),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: box.leadingAnchor, constant: 20),
            row.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -20),
            row.bottomAnchor.constraint(equalTo: box.bottomAnchor, constant: -18)])
        panel.contentView = box
        panel.setContentSize(box.fittingSize)
        if let f = (NSApp.keyWindow ?? NSApp.mainWindow)?.frame {
            panel.setFrameOrigin(NSPoint(x: f.midX - panel.frame.width / 2, y: f.midY - panel.frame.height / 2))
        } else { panel.center() }
        _ = runDrawn(panel)
        panel.orderOut(nil)
        return pressed
    }
    @objc private func press(_ b: NSButton) { pressed = b.tag; NSApp.stopModal() }
}

@MainActor
func showError(_ text: String, _ detail: String = "") { _ = Message.ask(text, detail.prefix(1).uppercased() + detail.dropFirst()) }

@MainActor
func confirm(_ text: String, _ detail: String, ok: String) -> Bool { Message.ask(text, detail, [ok, T("ยกเลิก", "Cancel")]) == 0 }
