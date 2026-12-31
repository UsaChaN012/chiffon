import AppKit
import ImageIO

// Usage: tests <empty work dir>
let work = URL(fileURLWithPath: CommandLine.arguments[1])
let fm = FileManager.default
var bad = 0
setvbuf(stdout, nil, _IOLBF, 0)
DispatchQueue.global().asyncAfter(deadline: .now() + 50) { print("FAIL timed out"); exit(2) }
func check(_ ok: Bool, _ name: String) { print(ok ? "PASS" : "FAIL", name); if !ok { bad += 1 } }
func dir(_ n: String) -> URL { let u = work.appendingPathComponent(n); try! fm.createDirectory(at: u, withIntermediateDirectories: true); return u }

/// Four colour quadrants: red top-left, green top-right, blue bottom-left, white bottom-right.
func sample(_ w: Int, _ h: Int) -> CGImage {
    let c = try! Ops.context(w, h)
    let W = CGFloat(w) / 2, H = CGFloat(h) / 2
    for (x, y, r, g, b) in [(0.0, H, 1.0, 0.0, 0.0), (W, H, 0, 1, 0), (0, 0, 0, 0, 1), (W, 0, 1, 1, 1)] {
        c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1)); c.fill(CGRect(x: x, y: y, width: W, height: H))
    }
    return c.makeImage()!
}
func px(_ i: CGImage, _ x: Int, _ y: Int) -> String {
    let c = try! Ops.context(i.width, i.height)
    c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
    let p = c.data!.assumingMemoryBound(to: UInt8.self) + y * c.bytesPerRow + x * 4
    let on = (p[0] > 150, p[1] > 150, p[2] > 150)
    switch on { case (true, false, false): return "R"; case (false, true, false): return "G"; case (false, false, true): return "B"
    case (true, true, true): return "W"; case (false, false, false): return "K"; default: return "?" }
}
func corners(_ i: CGImage) -> String {
    let x = i.width - 6, y = i.height - 6
    return px(i, 5, 5) + px(i, x, 5) + px(i, 5, y) + px(i, x, y)
}
func write(_ u: URL, _ i: CGImage, _ props: [CFString: Any] = [:], type: String = "public.jpeg") {
    let d = CGImageDestinationCreateWithURL(u as CFURL, type as CFString, 1, nil)!
    CGImageDestinationAddImage(d, i, props as CFDictionary); CGImageDestinationFinalize(d)
}

let img = sample(400, 200)
check(corners(img) == "RGBW", "sample")
check(corners(Ops.oriented(img, .right)) == "BRWG" && Ops.oriented(img, .right).width == 200, "rotate right")
check(corners(Ops.oriented(img, .left)) == "GWRB", "rotate left")
check(corners(Ops.oriented(img, .upMirrored)) == "GRWB", "flip horizontal")
check(corners(Ops.oriented(img, .downMirrored)) == "BWRG", "flip vertical")
check(corners(try! Ops.rotate(img, degrees: 90, background: .white)) == "BRWG", "free rotation is clockwise")
check(corners(img.cropping(to: CGRect(x: 0, y: 0, width: 100, height: 100))!) == "RRRR", "crop uses top-left origin")
check(corners(Ops.effect(img, .negative)!) == "??" + "?K" , "negative")
let part = Ops.effect(img, .negative, in: CGRect(x: 200, y: 100, width: 200, height: 100))!
check(corners(part) == "RGBK", "effect stays inside selection")
for e in Effect.allCases { let r = Ops.effect(img, e); check(r?.width == 400 && r?.height == 200, "effect \(e)") }
check(corners(Ops.adjust(img, Adjustments())!) == "RGBW", "neutral adjust keeps colours")
let hot = Ops.adjust(sample(50, 50), Adjustments(warmth: 100))!, cold = Ops.adjust(sample(50, 50), Adjustments(warmth: -100))!
func blue(_ i: CGImage) -> Int { let c = try! Ops.context(50, 50); c.draw(i, in: CGRect(x: 0, y: 0, width: 50, height: 50))
    let p = c.data!.assumingMemoryBound(to: UInt8.self) + 45 * c.bytesPerRow + 45 * 4; return Int(p[2]) - Int(p[0]) }
check(blue(hot) < blue(cold), "warmth slider direction \(blue(hot)) \(blue(cold))")
let txt = try! Ops.drawText(sample(400, 200), "HHHH", font: .boldSystemFont(ofSize: 60), color: .black, shadow: false) { _ in CGPoint(x: 0, y: 0) }
var inked = false; for x in 0..<150 where px(txt, x, 40) == "K" { inked = true }
check(inked && corners(txt).hasSuffix("BW"), "text lands at the top-left")

let f = dir("formats")
for o in OutputFormat.available {
    let u = f.appendingPathComponent("a." + o.rawValue)
    do { try Saver.save(img, to: u, format: o); let l = try Loader.load(u)
        check(corners(l.image) == "RGBW", "round trip \(o.rawValue)") } catch { check(false, "round trip \(o.rawValue): \(error.localizedDescription)") }
}
print("formats:", OutputFormat.available.map(\.rawValue))

let s = dir("src")
let exif: [CFString: Any] = [kCGImagePropertyOrientation: 6,
    kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFModel: "TestCam", kCGImagePropertyTIFFOrientation: 6],
    kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2024:05:06 07:08:09"],
    kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 13.7, kCGImagePropertyGPSLatitudeRef: "N"]]
write(s.appendingPathComponent("p1.jpg"), img, exif)
write(s.appendingPathComponent("p2.png"), sample(1000, 600), type: "public.png")
write(s.appendingPathComponent("p10.jpg"), sample(3000, 2000))
try! "broken".write(to: s.appendingPathComponent("p11.jpg"), atomically: true, encoding: .utf8)
let up = try! Loader.load(s.appendingPathComponent("p1.jpg"))
check(corners(up.image) == "BRWG", "EXIF orientation applied")

let o = dir("out")
var j = BatchJob()
j.files = ["p1.jpg", "p2.png", "p10.jpg", "p11.jpg"].map(s.appendingPathComponent)
j.outputDir = o; j.format = .jpg; j.resize = .longEdge(800); j.pattern = "$D_$N_###"; j.startNumber = 7
var r = j.run { _ in true }
let names = r.done.map { $0.1.lastPathComponent }
check(names == ["2024-05-06_p1_007.jpg", "nodate_p2_008.jpg", "nodate_p10_009.jpg"], "batch names \(names)")
check(r.failed.count == 1, "broken file reported, batch continues")
let b1 = try! Loader.load(r.done[0].1), b2 = try! Loader.load(r.done[1].1)
check(b1.image.width == 200, "small file not enlarged")
check(b2.image.width == 800 && b2.image.height == 480, "long edge 800")
check(corners(b1.image) == "BRWG", "orientation not applied twice")
check((b1.properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String == "TestCam", "metadata kept")
j.keepMetadata = false
r = j.run { _ in true }
check(r.done[0].1.lastPathComponent == "2024-05-06_p1_007 (2).jpg", "existing output is never overwritten")
check(try! Loader.load(r.done[0].1).properties[kCGImagePropertyGPSDictionary] == nil, "metadata stripped incl. GPS")
let before = try! Data(contentsOf: s.appendingPathComponent("p1.jpg"))
j.outputDir = nil; j.pattern = "$N"; j.files = [s.appendingPathComponent("p1.jpg")]
r = j.run { _ in true }
check(try! Data(contentsOf: s.appendingPathComponent("p1.jpg")) == before && r.done[0].1.lastPathComponent == "p1 (2).jpg", "original untouched")

let n = dir("ren")
for k in 1...3 { try! "\(k)".write(to: n.appendingPathComponent("\(k).jpg"), atomically: true, encoding: .utf8) }
try! "keep".write(to: n.appendingPathComponent("4.jpg"), atomically: true, encoding: .utf8)
var q = BatchJob(); q.mode = .renameOnly; q.pattern = "#"; q.startNumber = 2
q.files = (1...3).map { n.appendingPathComponent("\($0).jpg") }
r = q.run { _ in true }
func text(_ s: String) -> String? { try? String(contentsOf: n.appendingPathComponent(s), encoding: .utf8) }
check(text("2.jpg") == "1" && text("3.jpg") == "2" && text("4 (2).jpg") == "3" && text("4.jpg") == "keep", "overlapping rename loses nothing")
check(try! fm.contentsOfDirectory(atPath: n.path).count == 4, "no temp files left")
check(BatchJob.expand("a/b:$N", url: URL(fileURLWithPath: "/x.jpg"), number: 1, size: nil, date: nil) == "a-b-x", "unsafe name characters")

// Lossless JPEG
do {
    let l = dir("lossless")
    /// Detailed picture, so any recompression would show.
    func detailed(_ w: Int, _ h: Int) -> CGImage {
        let c = try! Ops.context(w, h); c.draw(sample(w, h), in: CGRect(x: 0, y: 0, width: w, height: h))
        var g = SystemRandomNumberGenerator()
        for _ in 0..<400 { c.setFillColor(CGColor(srgbRed: .random(in: 0...1, using: &g), green: .random(in: 0...1, using: &g), blue: .random(in: 0...1, using: &g), alpha: 0.5))
            c.fillEllipse(in: CGRect(x: .random(in: 0...Double(w), using: &g), y: .random(in: 0...Double(h), using: &g), width: 23, height: 17)) }
        return c.makeImage()!
    }
    func pixels(_ i: CGImage) -> [UInt8] {
        let c = try! Ops.context(i.width, i.height); c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return (0..<i.height).flatMap { y in Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self) + y * c.bytesPerRow, count: i.width * 4)) }
    }
    func meanDiff(_ a: CGImage, _ b: CGImage) -> Double {
        guard a.width == b.width, a.height == b.height else { return 999 }
        return zip(pixels(a), pixels(b)).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.width * a.height * 4)
    }
    func shown(_ d: Data) -> CGImage { let u = l.appendingPathComponent("view.jpg"); try! d.write(to: u); return try! Loader.load(u).image }
    func coefs(_ d: Data) -> Coefficients { try! JPEGFile(d).decode() }
    let gray = { () -> CGImage in
        let c = CGContext(data: nil, width: 160, height: 96, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        c.draw(detailed(160, 96), in: CGRect(x: 0, y: 0, width: 160, height: 96)); return c.makeImage()! }()
    var kinds: [(String, CGImage, [CFString: Any])] = []
    for q in [0.5, 1.0] { for prog in [false, true] {
        kinds.append(("q\(q) prog \(prog)", detailed(320, 192), [kCGImageDestinationLossyCompressionQuality: q, kCGImagePropertyJFIFDictionary: [kCGImagePropertyJFIFIsProgressive: prog]]))
    } }
    kinds.append(("gray", gray, [:]))
    kinds.append(("EXIF-turned", detailed(320, 192), exif))
    var sampling = Set<String>(), progressives = 0
    let turns: [(Turn, CGImagePropertyOrientation)] = [(.right, .right), (.left, .left), (.half, .down), (.mirrorH, .upMirrored), (.mirrorV, .downMirrored)]
    for (name, im, props) in kinds {
        let u = l.appendingPathComponent("k.jpg"); write(u, im, props)
        let d = try! Data(contentsOf: u), f = try! JPEGFile(d), base = shown(d), planes = Reference.planes(coefs(d))
        sampling.insert("\(f.components.count):\(f.hMax)x\(f.vMax)"); if f.progressive { progressives += 1 }
        for (t, o) in turns {
            let r = try! LosslessJPEG.turned(d, t)
            // Every stored sample, in every colour channel, must land in the right place unchanged.
            let whole = Turn(exif: name == "EXIF-turned" ? 6 : 1).then(t)
            let exact = Reference.worst(planes, Reference.planes(coefs(r.data)), whole)
            let luma = Reference.luma(shown(r.data), Ops.oriented(base, o)), rgb = meanDiff(shown(r.data), Ops.oriented(base, o))
            check(r.method == .blocks && exact < 1e-6 && luma < 0.6 && rgb < 0.6, "lossless \(name) \(t.exif): sample error \(exact < 1e-6 ? "0" : "\(exact)"), macOS luma \(String(format: "%.3f", luma)) rgb \(String(format: "%.3f", rgb))")
        }
        var x = d; for _ in 0..<4 { x = try! LosslessJPEG.turned(x, .right).data }
        let upright = try! LosslessJPEG.turned(try! LosslessJPEG.turned(d, .right).data, .left).data
        check(coefs(x).sameCoefficients(as: coefs(upright)), "\(name): four turns give identical data")
        if name != "EXIF-turned" { check(coefs(x).sameCoefficients(as: coefs(d)), "\(name): stored data identical after a full circle")
            // macOS decodes progressive and sequential files by different routes, so compare pixels for the same kind only.
            if !f.progressive { check(pixels(shown(x)) == pixels(base), "\(name): macOS shows identical pixels after a full circle") }
            else { print("progressive vs sequential, same data: luma", Reference.luma(shown(x), base), "rgb", meanDiff(shown(x), base)) } }
    }
    print("sampling:", sampling, "progressive:", progressives)
    check(sampling.count >= 3 && progressives == 2, "covers several JPEG layouts")
    for a in 1...8 { for b in 1...8 {
        let want = Ops.oriented(Ops.oriented(img, .init(rawValue: UInt32(a))!), .init(rawValue: UInt32(b))!)
        if corners(want) != corners(Ops.oriented(img, .init(rawValue: UInt32(Turn(exif: a).then(Turn(exif: b)).exif))!)) { check(false, "turn \(a) then \(b)") }
    } }
    let noisy = detailed(37, 23), np = pixels(noisy)
    for e in 2...8 {
        let t = Turn(exif: e), r = Ops.oriented(noisy, .init(rawValue: UInt32(e))!), rp = pixels(r)
        var ok = r.width == (t.transpose ? 23 : 37)
        for Y in 0..<r.height { for X in 0..<r.width {
            let a = t.flipH ? r.width - 1 - X : X, b = t.flipV ? r.height - 1 - Y : Y, sx = t.transpose ? b : a, sy = t.transpose ? a : b
            if ok, rp[(Y * r.width + X) * 4..<(Y * r.width + X) * 4 + 4] != np[(sy * 37 + sx) * 4..<(sy * 37 + sx) * 4 + 4] { ok = false }
        } }
        check(ok, "ordinary rotation \(e) moves pixels exactly")
    }
    // Sizes that do not fill whole blocks: nothing trimmed, picture bytes untouched
    for props in [[:], exif, [kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2024:05:06 07:08:09"]]] as [[CFString: Any]] {
        let u = l.appendingPathComponent("odd.jpg"); write(u, detailed(333, 201), props)
        let d = try! Data(contentsOf: u)
        for (t, o) in turns {
            let r = try! LosslessJPEG.turned(d, t)
            check(Reference.luma(shown(r.data), Ops.oriented(shown(d), o)) < 0.6, "odd size keeps every pixel (\(r.method))")
        }
    }
    // Crop, also on a picture with an EXIF rotation
    for props in [[:], exif] as [[CFString: Any]] {
        let u = l.appendingPathComponent("crop.jpg"); write(u, detailed(333, 201), props)
        let d = try! Data(contentsOf: u), base = shown(d)
        let c = shown(try! LosslessJPEG.cropped(d, CGRect(x: 40, y: 50, width: 90, height: 100)))
        check((90...105).contains(c.width) && (100...115).contains(c.height), "crop size \(c.width)x\(c.height)")
        var best = 999.0
        for dx in 0...15 { for dy in 0...15 { for right in [false, true] {
            let x = right ? 40 : 40 - dx
            if let p = base.cropping(to: CGRect(x: x, y: 50 - dy, width: c.width, height: c.height)), dx == 0 || !right, 50 - dy + c.height >= 150, dy <= c.height - 100, x + c.width >= 130 { best = min(best, meanDiff(p, c)) }
        } } }
        check(best < 1.5, "crop contains the selection, diff \(String(format: "%.3f", best))")
    }
    let meta = try! Data(contentsOf: s.appendingPathComponent("p1.jpg"))
    let kept = l.appendingPathComponent("kept.jpg"), bare = l.appendingPathComponent("bare.jpg")
    try! LosslessJPEG.turned(meta, .right).data.write(to: kept); try! LosslessJPEG.turned(meta, .right, stripMetadata: true).data.write(to: bare)
    let kp = try! Loader.load(kept).properties, bp = try! Loader.load(bare).properties
    check((kp[kCGImagePropertyTIFFDictionary] as? [CFString: Any])?[kCGImagePropertyTIFFModel] as? String == "TestCam" && kp[kCGImagePropertyGPSDictionary] != nil, "lossless keeps metadata")
    check(bp[kCGImagePropertyGPSDictionary] == nil && corners(try! Loader.load(bare).image) == "WBGR", "lossless strip keeps the picture upright")
    // Damaged files are refused, never crash
    let good = try! Data(contentsOf: l.appendingPathComponent("k.jpg"))
    check((try? LosslessJPEG.turned(good.prefix(good.count / 2), .right)) == nil, "truncated file refused")
    for k in 0..<300 { var x = good; x[(k * 7919) % x.count] ^= UInt8(1 + k % 255); _ = try? LosslessJPEG.turned(x, .right); _ = try? LosslessJPEG.cropped(x, CGRect(x: 20, y: 20, width: 50, height: 50)) }
    check(true, "300 corrupted files did not crash")
    var lj = BatchJob(); lj.files = [s.appendingPathComponent("p10.jpg")]; lj.outputDir = l; lj.format = .jpg; lj.rotate = 90; lj.losslessJPEG = true
    let lr = lj.run { _ in true }
    check(lr.done.count == 1 && corners(try! Loader.load(lr.done[0].1).image) == "BRWG", "batch lossless rotate")
    // Speed on a camera-sized picture
    let big = l.appendingPathComponent("big.jpg"); write(big, detailed(6000, 4000))
    let t0 = Date(); _ = try! LosslessJPEG.turned(try! Data(contentsOf: big), .right); print("24 MP turn:", String(format: "%.2f s", Date().timeIntervalSince(t0)))
}

// Animated GIF and multi-page TIFF
for (name, type, props) in [("anim.gif", "com.compuserve.gif", [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as [CFString: Any]), ("pages.tiff", "public.tiff", [:])] {
    let d = CGImageDestinationCreateWithURL(f.appendingPathComponent(name) as CFURL, type as CFString, 2, nil)!
    CGImageDestinationAddImage(d, img, props as CFDictionary); CGImageDestinationAddImage(d, Ops.oriented(img, .down), props as CFDictionary)
    CGImageDestinationFinalize(d)
}
let g = try! Loader.load(f.appendingPathComponent("anim.gif")), t = try! Loader.load(f.appendingPathComponent("pages.tiff"), page: 1)
check(g.isAnimated && g.pageCount == 2 && Loader.frames(f.appendingPathComponent("anim.gif"))?.count == 2, "animated GIF")
check(!t.isAnimated && t.pageCount == 2 && corners(t.image) == "WBGR", "multi-page TIFF")

// User interface, rendered from our own views without screen recording
MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let d = AppDelegate()
    app.delegate = d
    d.applicationWillFinishLaunching(Notification(name: .init("x")))
    let v = d.viewer!
    func spin(_ s: Double) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }
    @MainActor func press(_ code: UInt16, _ m: NSEvent.ModifierFlags = []) {
        // Characters are Thai on purpose: shortcuts must work by key position.
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: m, timestamp: 0, windowNumber: v.window.windowNumber,
                                 context: nil, characters: "พ", charactersIgnoringModifiers: "พ", isARepeat: false, keyCode: code)!
        v.canvas.keyDown(with: e)
    }
    var foreign: [String] = []      // texts in the wrong language, or cut off
    @MainActor func inspect(_ s: String, _ place: String) {
        let hasThai = s.unicodeScalars.contains { (0xE00...0xE7F).contains($0.value) }
        if hasThai, !Language.thai, s != "ไทย", s != "ภาษา / Language", s != "สวัสดี" { foreign.append("\(place): \(s)") }
    }
    @MainActor func shot(_ w: NSWindow, _ name: String) {
        func walk(_ x: NSView) {
            if let t = x as? NSTextField {
                inspect(t.stringValue, name)
                if !t.isEditable, t.lineBreakMode != .byTruncatingMiddle, t.lineBreakMode != .byTruncatingTail, !t.isHidden, t.maximumNumberOfLines == 1 || !(t.cell?.wraps ?? false),
                   t.intrinsicContentSize.width > t.bounds.width + 1 { foreign.append("\(name) cut off: \(t.stringValue)") }
            }
            if let b = x as? NSButton { inspect(b.title, name); if let p = b as? NSPopUpButton { p.itemTitles.forEach { inspect($0, name) } } }
            x.subviews.forEach(walk)
        }
        walk(w.contentView!); inspect(w.title, name)
        w.toolbar?.items.forEach { inspect($0.label, name); inspect($0.toolTip ?? "", name) }
        w.displayIfNeeded()
        let view = w.contentView!.superview!
        let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: rep)
        try! rep.representation(using: .png, properties: [:])!.write(to: work.appendingPathComponent(name))
    }
    try! fm.removeItem(at: s.appendingPathComponent("p1 (2).jpg"))
    v.open([s.appendingPathComponent("p1.jpg")]); spin(0.5)
    check(v.files.map(\.lastPathComponent) == ["p1.jpg", "p2.png", "p10.jpg", "p11.jpg"], "folder listed in natural order")
    press(49); check(v.url?.lastPathComponent == "p2.png", "Space = next")
    press(51); check(v.url?.lastPathComponent == "p1.jpg", "Backspace = previous")
    press(15); check(corners(v.canvas.image!) == "WBGR" && v.dirty, "R rotates right on Thai layout")
    v.undoEdit(); check(corners(v.canvas.image!) == "BRWG" && !v.dirty, "undo")
    v.redoEdit(); v.undoEdit()
    press(119); check(v.canvas.image == nil && v.url?.lastPathComponent == "p11.jpg", "broken file does not crash")
    press(115); press(49); spin(0.3)
    v.canvas.selection = CGRect(x: 100, y: 100, width: 500, height: 300)
    shot(v.window, "viewer.png")
    v.crop(); check(v.canvas.image!.width == 500 && v.canvas.selection == nil, "crop to selection")
    v.undoEdit()
    press(24); check(v.canvas.fit == .free, "zoom in"); press(18); check(v.canvas.zoom == 1, "100%")
    v.startShow(0.2, random: false, loop: true); spin(0.3); v.stopShow()
    check(v.url?.lastPathComponent == "p10.jpg", "slideshow advances")
    press(17); spin(1); shot(NSApp.windows.first { $0.title.hasPrefix(T("ภาพย่อ", "Thumbnails")) }!, "thumbs.png")
    check(v.thumbs.grid.selectionIndexPaths == [IndexPath(item: 2, section: 0)], "thumbnails highlight the open picture")
    check(v.thumbs.grid.item(at: 2)?.view.layer?.backgroundColor != nil, "highlight is drawn")

    /// Opens a dialog, lets `act` use it, takes a picture, then confirms or cancels.
    @MainActor func dialog(_ name: String, ok: Bool, _ open: () -> Void, _ act: @escaping @MainActor ([NSTextField], [NSSlider]) -> Void = { _, _ in }) {
        var seen = false
        let t = Timer(timeInterval: 0.3, repeats: false) { _ in MainActor.assumeIsolated {
            guard let w = NSApp.modalWindow else { return }
            seen = true
            check(w.isOpaque && !NSStringFromClass(type(of: w.contentView!.superview!)).contains("Glass"), "dialog \(name) is solid")
            func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
            let vs = all(w.contentView!)
            act(vs.compactMap { $0 as? NSTextField }.filter(\.isEditable), vs.compactMap { $0 as? NSSlider })
            shot(w, "dialog-\(name).png")
            let buttons = vs.compactMap { $0 as? NSButton }.filter { $0.target is Form || $0.target is Message }   // cancel, then OK
            (ok ? buttons.last : buttons.first)!.performClick(nil)
            // stopModal only takes effect after another event, which a real click would supply.
            NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
        } }
        RunLoop.main.add(t, forMode: .common)
        open()
        check(seen, "dialog \(name) opens")
    }
    let jpg = s.appendingPathComponent("p10.jpg"), jpgBefore = try! Data(contentsOf: jpg)
    dialog("lossless", ok: true) { v.lossless() }
    check(v.url?.lastPathComponent == "p10 (2).jpg" && corners(v.canvas.image!) == "BRWG" && (try! Data(contentsOf: jpg)) == jpgBefore, "lossless dialog makes a new file")
    try! fm.removeItem(at: v.url!); v.open([jpg])
    var answer = false
    dialog("confirm", ok: true) { answer = confirm(T("ย้าย p10.jpg ไปถังขยะ?", "Move p10.jpg to the Trash?"), T("กู้คืนได้จากถังขยะ", "You can get it back from the Trash."), ok: T("ย้ายไปถังขยะ", "Move to Trash")) }
    check(answer, "confirm: OK means yes")
    dialog("confirm2", ok: false) { answer = confirm(T("ย้าย p10.jpg ไปถังขยะ?", "Move p10.jpg to the Trash?"), T("กู้คืนได้จากถังขยะ", "You can get it back from the Trash."), ok: T("ย้ายไปถังขยะ", "Move to Trash")) }
    check(!answer, "confirm: cancel means no")
    dialog("error", ok: true) { showError(T("ใช้ได้เฉพาะไฟล์ JPG", "This works with JPG files only")) }
    v.rotateRight()
    dialog("unsaved", ok: false) { v.nextFile() }        // the leftmost button is "do not save"
    check(v.url?.lastPathComponent == "p11.jpg" && !v.dirty, "unsaved changes: discard moves on")
    v.open([jpg]); v.rotateRight()
    var titles: [String] = []
    let esc = Timer(timeInterval: 0.3, repeats: false) { _ in MainActor.assumeIsolated {
        func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
        let b = all(NSApp.modalWindow!.contentView!).compactMap { $0 as? NSButton }
        titles = b.map(\.title); b.first { $0.title == T("ยกเลิก", "Cancel") }!.performClick(nil)
        NSApp.postEvent(NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)!, atStart: false)
    } }
    RunLoop.main.add(esc, forMode: .common); v.nextFile()
    check(titles == [T("ไม่บันทึก", "Don't Save"), T("ยกเลิก", "Cancel"), T("บันทึกเป็น…", "Save As…")] && v.url == jpg && v.dirty, "unsaved changes: cancel keeps the edit")
    v.undoEdit()
    dialog("info", ok: true) { v.showInfo() }
    dialog("resize", ok: true, { v.resize() }) { f, _ in
        f[0].stringValue = "1500"; (f[0] as! ClosureField).onChange?("1500")
        check(f[1].stringValue == "1000" && f[2].stringValue == "50", "resize keeps proportions")
    }
    check(v.canvas.image!.width == 1500 && v.canvas.image!.height == 1000, "resize applied"); v.undoEdit()
    dialog("text", ok: true, { v.insertText() }) { f, _ in f[0].stringValue = "สวัสดี" }
    check(v.dirty, "text applied"); v.undoEdit()
    dialog("adjust", ok: false, { v.adjustColors() }) { _, sl in
        sl[2].doubleValue = 0; sl[2].sendAction(sl[2].action, to: sl[2].target)
        check(v.canvas.preview != nil, "live colour preview")
    }
    check(!v.dirty && v.canvas.preview == nil, "cancelled adjust changes nothing")
    dialog("rotate", ok: true) { v.rotateCustom() }
    check(v.canvas.image!.width > 3000, "custom rotation applied"); v.undoEdit()
    dialog("border", ok: true) { v.addBorder() }
    check(v.canvas.image!.width == 3040, "border applied"); v.undoEdit()

    // Screenshot selection: a drag in points becomes pixels, top-left origin
    var picked: CGRect?? = nil
    let pw = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
    pw.isReleasedWhenClosed = false
    let pv = PickView(img) { picked = .some($0) }
    pw.contentView = pv
    @MainActor func mouse(_ t: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) -> NSEvent {
        NSEvent.mouseEvent(with: t, location: NSPoint(x: x, y: y), modifierFlags: [], timestamp: 0, windowNumber: pw.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)! }
    pv.mouseDown(with: mouse(.leftMouseDown, 110, 90)); pv.mouseDragged(with: mouse(.leftMouseDragged, 190, 60)); pv.mouseUp(with: mouse(.leftMouseUp, 190, 60))
    check(picked == .some(CGRect(x: 220, y: 20, width: 160, height: 60)) && corners(img.cropping(to: picked!!)!) == "GGGG", "screenshot selection")
    check(!v.locked, "folder is not locked outside the sandbox")
    check(Access.covers(work, s) && !Access.covers(s, work) && !Access.covers(work.appendingPathComponent("sr"), s), "folder coverage")

    v.batch.open(adding: [s]); spin(0.4)
    check(v.batch.files.count == 4 && v.batch.job() != nil, "batch window takes a folder")
    shot(NSApp.windows.first { $0.title.hasPrefix(T("แปลงไฟล์", "Batch")) }!, "batch.png")
    var broken: [String] = []
    for top in NSApp.mainMenu!.items { for i in top.submenu!.items where i.target === v && !v.responds(to: i.action) { broken.append(i.title) } }
    @MainActor func menus(_ m: NSMenu) { inspect(m.title, "menu"); m.items.forEach { inspect($0.title, "menu"); if let s = $0.submenu { menus(s) } } }
    menus(NSApp.mainMenu!); Effect.allCases.forEach { inspect($0.name, "effect") }
    check(foreign.isEmpty, "all text is in the chosen language and fits \(foreign)")
    check(NSApp.mainMenu!.items.count == 5 && broken.isEmpty, "every menu item has a working action \(broken)")
}
print(bad == 0 ? "ALL PASSED" : "\(bad) FAILED")
exit(bad == 0 ? 0 : 1)
