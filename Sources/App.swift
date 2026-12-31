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
        app.addItem(withTitle: T("เกี่ยวกับ Chiffon", "About Chiffon"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        line(app)
        let lang = NSMenu(title: "ภาษา / Language")
        for (name, code) in [(T("ตามเครื่อง Mac", "Same as Mac"), ""), ("ไทย", "th"), ("English", "en")] {
            let m = lang.addItem(withTitle: name, action: #selector(Viewer.setLanguage(_:)), keyEquivalent: "")
            m.representedObject = code; m.target = v
        }
        app.addItem(withTitle: "ภาษา / Language", action: nil, keyEquivalent: "").submenu = lang
        line(app)
        app.addItem(withTitle: T("ซ่อน Chiffon", "Hide Chiffon"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h").keyEquivalentModifierMask = [.command, .option]
        app.addItem(withTitle: T("ออกจาก Chiffon", "Quit Chiffon"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        let f = menu(T("ไฟล์", "File"))
        add(f, T("เปิด…  (O)", "Open…  (O)"), #selector(Viewer.openDialog), "o")
        add(f, T("ภาพย่อ  (T)", "Thumbnails  (T)"), #selector(Viewer.openThumbs))
        add(f, T("สไลด์โชว์…  (W)", "Slideshow…  (W)"), #selector(Viewer.slideshow))
        add(f, T("แปลง / เปลี่ยนชื่อหลายไฟล์…  (B)", "Batch Convert / Rename…  (B)"), #selector(Viewer.openBatch))
        line(f)
        add(f, T("บันทึกทับ", "Save"), #selector(Viewer.save), "s")
        add(f, T("บันทึกเป็น…  (S)", "Save As…  (S)"), #selector(Viewer.saveAs), "s", [.command, .shift])
        line(f)
        add(f, T("เปลี่ยนชื่อ…  (F2)", "Rename…  (F2)"), #selector(Viewer.rename))
        add(f, T("ย้ายไปที่…  (F7)", "Move To…  (F7)"), #selector(Viewer.moveTo))
        add(f, T("คัดลอกไปที่…  (F8)", "Copy To…  (F8)"), #selector(Viewer.copyTo))
        add(f, T("ย้ายไปถังขยะ", "Move to Trash"), #selector(Viewer.trash), "\u{8}")
        add(f, T("แสดงใน Finder", "Show in Finder"), #selector(Viewer.reveal))
        line(f)
        add(f, T("จับภาพบางส่วนของหน้าจอ  (C)", "Capture Part of Screen  (C)"), #selector(Viewer.captureArea))
        add(f, T("จับภาพทั้งจอ", "Capture Whole Screen"), #selector(Viewer.captureScreen))
        add(f, T("ตั้งเป็นภาพพื้นหลัง…", "Set as Wallpaper…"), #selector(Viewer.setWallpaper))
        add(f, T("พิมพ์…", "Print…"), #selector(Viewer.printImage), "p")
        line(f)
        f.addItem(withTitle: T("ปิดหน้าต่าง", "Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")

        let e = menu(T("แก้ไข", "Edit"))
        e.addItem(withTitle: T("ย้อนกลับ", "Undo"), action: Selector(("undo:")), keyEquivalent: "z")
        e.addItem(withTitle: T("ทำซ้ำ", "Redo"), action: Selector(("redo:")), keyEquivalent: "Z")
        line(e)
        e.addItem(withTitle: T("ตัด", "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        e.addItem(withTitle: T("คัดลอก", "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        e.addItem(withTitle: T("วาง", "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        e.addItem(withTitle: T("เลือกทั้งหมด", "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        line(e)
        add(e, T("ครอปตามกรอบ", "Crop to Selection"), #selector(Viewer.crop), "y")
        add(e, T("ใส่ข้อความ…", "Add Text…"), #selector(Viewer.insertText), "t")

        let i = menu(T("รูปภาพ", "Image"))
        add(i, T("ข้อมูลรูป…  (I)", "Image Info…  (I)"), #selector(Viewer.showInfo))
        line(i)
        add(i, T("ปรับขนาด…", "Resize…"), #selector(Viewer.resize), "r")
        add(i, T("หมุนซ้าย  (L)", "Rotate Left  (L)"), #selector(Viewer.rotateLeft))
        add(i, T("หมุนขวา  (R)", "Rotate Right  (R)"), #selector(Viewer.rotateRight))
        add(i, T("หมุนตามองศา…", "Rotate by Angle…"), #selector(Viewer.rotateCustom), "u")
        add(i, T("กลับซ้ายขวา  (H)", "Flip Horizontally  (H)"), #selector(Viewer.flipH))
        add(i, T("กลับบนล่าง  (V)", "Flip Vertically  (V)"), #selector(Viewer.flipV))
        add(i, T("แก้ JPG แบบไม่เสียคุณภาพ…  (⇧J)", "Lossless JPG Edit…  (⇧J)"), #selector(Viewer.lossless))
        add(i, T("เพิ่มขอบ…", "Add Border…"), #selector(Viewer.addBorder))
        line(i)
        add(i, T("ปรับสี…  (⇧G)", "Adjust Colors…  (⇧G)"), #selector(Viewer.adjustColors))
        add(i, T("ปรับสีอัตโนมัติ  (⇧U)", "Auto Adjust Colors  (⇧U)"), #selector(Viewer.autoAdjust))
        let fx = NSMenu(title: T("เอฟเฟกต์", "Effect"))
        for x in Effect.allCases where x != .auto {
            let m = fx.addItem(withTitle: x.name + (x == .sharpen ? "  (⇧S)" : ""), action: #selector(Viewer.applyEffect(_:)), keyEquivalent: "")
            m.representedObject = x.rawValue
            m.target = v
        }
        i.addItem(withTitle: T("เอฟเฟกต์", "Effect"), action: nil, keyEquivalent: "").submenu = fx

        let w = menu(T("มุมมอง", "View"))
        add(w, T("รูปถัดไป  (→ / Space)", "Next Picture  (→ / Space)"), #selector(Viewer.nextFile))
        add(w, T("รูปก่อนหน้า  (← / ⌫)", "Previous Picture  (← / ⌫)"), #selector(Viewer.prevFile))
        add(w, T("หน้าถัดไปในไฟล์  (.)", "Next Page in File  (.)"), #selector(Viewer.nextPage))
        add(w, T("หน้าก่อนในไฟล์  (,)", "Previous Page in File  (,)"), #selector(Viewer.prevPage))
        line(w)
        add(w, T("ซูมเข้า  (+)", "Zoom In  (+)"), #selector(Viewer.zoomIn), "=")
        add(w, T("ซูมออก  (−)", "Zoom Out  (−)"), #selector(Viewer.zoomOut), "-")
        add(w, T("ขนาดจริง 100%  (1)", "Actual Size 100%  (1)"), #selector(Viewer.actualSize), "0")
        add(w, T("พอดีหน้าต่าง / ขยายเต็ม  (F)", "Fit Window / Fill  (F)"), #selector(Viewer.fitWindow))
        add(w, T("เต็มจอ  (Enter)", "Full Screen  (Enter)"), #selector(Viewer.toggleFull), "f", [.command, .control])
        line(w)
        for (n, t) in [T("เรียงตามชื่อ", "Sort by Name"), T("เรียงตามวันที่", "Sort by Date"), T("เรียงตามขนาด", "Sort by Size")].enumerated() {
            let m = w.addItem(withTitle: t, action: #selector(Viewer.setSort(_:)), keyEquivalent: "")
            m.tag = n; m.target = v
        }
        return bar
    }
}
