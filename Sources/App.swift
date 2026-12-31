import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var viewer: Viewer!

    func applicationWillFinishLaunching(_ n: Notification) {
        Access.restore()
        viewer = Viewer()
        NSApp.mainMenu = buildMenu()
    }
    func applicationDidFinishLaunching(_ n: Notification) { NSApp.activate(ignoringOtherApps: true) }
    func application(_ a: NSApplication, open urls: [URL]) { viewer.open(urls) }
    func applicationShouldTerminate(_ s: NSApplication) -> NSApplication.TerminateReply { viewer.settleChanges() ? .terminateNow : .terminateCancel }

    func buildMenu() -> NSMenu {
        let bar = NSMenu(), v = viewer!
        func menu(_ title: String) -> NSMenu {
            let i = NSMenuItem(), m = NSMenu(title: title)
            i.submenu = m; bar.addItem(i)
            return m
        }
        // Single-letter shortcuts are shown in the title; the canvas handles them itself.
        func add(_ m: NSMenu, _ t: String, _ a: Selector, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command, target: AnyObject? = nil) {
            let i = m.addItem(withTitle: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            i.target = target ?? v
        }
        func line(_ m: NSMenu) { m.addItem(.separator()) }

        let app = menu("Chiffon")
        app.addItem(withTitle: "เกี่ยวกับ Chiffon", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        line(app)
        app.addItem(withTitle: "ซ่อน Chiffon", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: "ออกจาก Chiffon", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let f = menu("ไฟล์")
        add(f, "เปิด…  (O)", #selector(Viewer.openDialog), "o")
        add(f, "ภาพย่อ  (T)", #selector(Viewer.openThumbs))
        add(f, "สไลด์โชว์…  (W)", #selector(Viewer.slideshow))
        add(f, "แปลง / เปลี่ยนชื่อหลายไฟล์…  (B)", #selector(Viewer.openBatch))
        line(f)
        add(f, "บันทึกทับ", #selector(Viewer.save), "s")
        add(f, "บันทึกเป็น…  (S)", #selector(Viewer.saveAs), "s", [.command, .shift])
        line(f)
        add(f, "เปลี่ยนชื่อ…  (F2)", #selector(Viewer.rename))
        add(f, "ย้ายไปที่…  (F7)", #selector(Viewer.moveTo))
        add(f, "คัดลอกไปที่…  (F8)", #selector(Viewer.copyTo))
        add(f, "ย้ายไปถังขยะ", #selector(Viewer.trash), "\u{8}")
        add(f, "แสดงใน Finder", #selector(Viewer.reveal))
        line(f)
        add(f, "จับภาพบางส่วนของหน้าจอ  (C)", #selector(Viewer.captureArea))
        add(f, "จับภาพทั้งจอ", #selector(Viewer.captureScreen))
        add(f, "ตั้งเป็นภาพพื้นหลัง…", #selector(Viewer.setWallpaper))
        add(f, "พิมพ์…", #selector(Viewer.printImage), "p")
        line(f)
        f.addItem(withTitle: "ปิดหน้าต่าง", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let e = menu("แก้ไข")
        e.addItem(withTitle: "ย้อนกลับ", action: Selector(("undo:")), keyEquivalent: "z")
        e.addItem(withTitle: "ทำซ้ำ", action: Selector(("redo:")), keyEquivalent: "Z")
        line(e)
        e.addItem(withTitle: "ตัด", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        e.addItem(withTitle: "คัดลอก", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        e.addItem(withTitle: "วาง", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        e.addItem(withTitle: "เลือกทั้งหมด", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        line(e)
        add(e, "ครอปตามกรอบ", #selector(Viewer.crop), "y")
        add(e, "ใส่ข้อความ…", #selector(Viewer.insertText), "t")

        let i = menu("รูปภาพ")
        add(i, "ข้อมูลรูป…  (I)", #selector(Viewer.showInfo))
        line(i)
        add(i, "ปรับขนาด…", #selector(Viewer.resize), "r")
        add(i, "หมุนซ้าย  (L)", #selector(Viewer.rotateLeft))
        add(i, "หมุนขวา  (R)", #selector(Viewer.rotateRight))
        add(i, "หมุนตามองศา…", #selector(Viewer.rotateCustom), "u")
        add(i, "กลับซ้ายขวา  (H)", #selector(Viewer.flipH))
        add(i, "กลับบนล่าง  (V)", #selector(Viewer.flipV))
        add(i, "แก้ JPG แบบไม่เสียคุณภาพ…  (⇧J)", #selector(Viewer.lossless))
        add(i, "เพิ่มขอบ…", #selector(Viewer.addBorder))
        line(i)
        add(i, "ปรับสี…  (⇧G)", #selector(Viewer.adjustColors))
        add(i, "ปรับสีอัตโนมัติ  (⇧U)", #selector(Viewer.autoAdjust))
        let fx = NSMenu(title: "เอฟเฟกต์")
        for x in Effect.allCases where x != .auto {
            let m = fx.addItem(withTitle: x.rawValue + (x == .sharpen ? "  (⇧S)" : ""), action: #selector(Viewer.applyEffect(_:)), keyEquivalent: "")
            m.representedObject = x.rawValue
            m.target = v
        }
        i.addItem(withTitle: "เอฟเฟกต์", action: nil, keyEquivalent: "").submenu = fx

        let w = menu("มุมมอง")
        add(w, "รูปถัดไป  (→ / Space)", #selector(Viewer.nextFile))
        add(w, "รูปก่อนหน้า  (← / ⌫)", #selector(Viewer.prevFile))
        add(w, "หน้าถัดไปในไฟล์  (.)", #selector(Viewer.nextPage))
        add(w, "หน้าก่อนในไฟล์  (,)", #selector(Viewer.prevPage))
        line(w)
        add(w, "ซูมเข้า  (+)", #selector(Viewer.zoomIn), "=")
        add(w, "ซูมออก  (−)", #selector(Viewer.zoomOut), "-")
        add(w, "ขนาดจริง 100%  (1)", #selector(Viewer.actualSize), "0")
        add(w, "พอดีหน้าต่าง / ขยายเต็ม  (F)", #selector(Viewer.fitWindow))
        add(w, "เต็มจอ  (Enter)", #selector(Viewer.toggleFull), "f", [.command, .control])
        line(w)
        for (n, t) in ["เรียงตามชื่อ", "เรียงตามวันที่", "เรียงตามขนาด"].enumerated() {
            let m = w.addItem(withTitle: t, action: #selector(Viewer.setSort(_:)), keyEquivalent: "")
            m.tag = n; m.target = v
        }
        return bar
    }
}
