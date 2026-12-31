import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

struct AppError: LocalizedError {
    let message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

// MARK: - Loading

struct LoadedImage {
    var image: CGImage
    var pageCount: Int
    var isAnimated: Bool
    var properties: [CFString: Any]
    var typeName: String
}

enum Loader {
    static func isSupported(_ url: URL) -> Bool {
        guard let t = UTType(filenameExtension: url.pathExtension) else { return false }
        return t.conforms(to: .image) || t.conforms(to: .pdf)
    }

    static func load(_ url: URL, page: Int = 0) throws -> LoadedImage {
        let type = UTType(filenameExtension: url.pathExtension)
        if type?.conforms(to: .pdf) == true { return try loadPDF(url, page: page) }
        if type?.conforms(to: .svg) == true { return try loadVector(url) }
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0 else {
            throw AppError(T("เปิดไฟล์นี้ไม่ได้: \(url.lastPathComponent)", "This file cannot be opened: \(url.lastPathComponent)"))
        }
        let count = CGImageSourceGetCount(src)
        let opts = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
        let index = min(max(page, 0), count - 1)
        guard var cg = CGImageSourceCreateImageAtIndex(src, index, opts) else {
            throw AppError(T("อ่านรูปไม่ได้: \(url.lastPathComponent)", "The picture cannot be read: \(url.lastPathComponent)"))
        }
        let props = CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [CFString: Any] ?? [:]
        if let o = props[kCGImagePropertyOrientation] as? UInt32, o > 1,
           let orientation = CGImagePropertyOrientation(rawValue: o) {
            cg = Ops.oriented(cg, orientation)
        }
        let uti = CGImageSourceGetType(src) as String? ?? ""
        let animated = count > 1 && frameDelay(props) != nil
        return LoadedImage(image: cg, pageCount: count, isAnimated: animated, properties: props,
                           typeName: UTType(uti)?.localizedDescription ?? uti)
    }

    static func frameDelay(_ props: [CFString: Any]) -> Double? {
        let keys: [(CFString, CFString, CFString)] = [
            (kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime),
            (kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime),
            (kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime)]
        for (dict, unclamped, clamped) in keys {
            guard let d = props[dict] as? [CFString: Any] else { continue }
            if let v = (d[unclamped] as? Double) ?? (d[clamped] as? Double) { return v < 0.02 ? 0.1 : v }
        }
        return nil
    }

    /// Frames of an animation, or nil if decoding them all would take too much memory.
    static func frames(_ url: URL) -> [(CGImage, Double)]? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let n = CGImageSourceGetCount(src)
        var out: [(CGImage, Double)] = []
        for i in 0..<n {
            guard let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { return nil }
            if i == 0, cg.width * cg.height * n > 400_000_000 { return nil }
            let p = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any] ?? [:]
            out.append((cg, frameDelay(p) ?? 0.1))
        }
        return out
    }

    static func thumbnail(_ url: URL, size: Int) -> CGImage? {
        if let src = CGImageSourceCreateWithURL(url as CFURL, nil),
           let t = CGImageSourceCreateThumbnailAtIndex(src, 0, [
               kCGImageSourceCreateThumbnailFromImageAlways: true,
               kCGImageSourceCreateThumbnailWithTransform: true,
               kCGImageSourceThumbnailMaxPixelSize: size] as CFDictionary) { return t }
        guard let full = try? load(url).image else { return nil }
        return Ops.resize(full, ResizeSpec.longEdge(size).target(full.width, full.height))
    }

    private static func loadPDF(_ url: URL, page: Int) throws -> LoadedImage {
        guard let doc = CGPDFDocument(url as CFURL), doc.numberOfPages > 0,
              let p = doc.page(at: min(max(page, 0), doc.numberOfPages - 1) + 1) else {
            throw AppError(T("เปิด PDF ไม่ได้: \(url.lastPathComponent)", "The PDF cannot be opened: \(url.lastPathComponent)"))
        }
        let box = p.getBoxRect(.cropBox)
        let turned = p.rotationAngle % 180 != 0
        let size = turned ? CGSize(width: box.height, height: box.width) : box.size
        let k = min(200.0 / 72.0, 10000 / max(size.width, size.height, 1))
        let w = max(1, Int(size.width * k)), h = max(1, Int(size.height * k))
        let ctx = try Ops.context(w, h)
        ctx.setFillColor(.white)
        ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        ctx.scaleBy(x: k, y: k)
        ctx.concatenate(p.getDrawingTransform(.cropBox, rect: CGRect(origin: .zero, size: size), rotate: 0, preserveAspectRatio: true))
        ctx.drawPDFPage(p)
        return LoadedImage(image: ctx.makeImage()!, pageCount: doc.numberOfPages, isAnimated: false, properties: [:], typeName: "PDF")
    }

    private static func loadVector(_ url: URL) throws -> LoadedImage {
        guard let img = NSImage(contentsOf: url), img.size.width > 0, img.size.height > 0 else {
            throw AppError(T("เปิด SVG ไม่ได้: \(url.lastPathComponent)", "The SVG cannot be opened: \(url.lastPathComponent)"))
        }
        let k = min(2, 8000 / max(img.size.width, img.size.height))
        let w = max(1, Int(img.size.width * k)), h = max(1, Int(img.size.height * k))
        let ctx = try Ops.context(w, h)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        img.draw(in: CGRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        return LoadedImage(image: ctx.makeImage()!, pageCount: 1, isAnimated: false, properties: [:], typeName: "SVG")
    }
}

// MARK: - Saving

enum OutputFormat: String, CaseIterable {
    case jpg, png, heic, tiff, gif, bmp, jp2, webp, avif, pdf

    var uti: String {
        switch self {
        case .jpg: return "public.jpeg"
        case .png: return "public.png"
        case .heic: return "public.heic"
        case .tiff: return "public.tiff"
        case .gif: return "com.compuserve.gif"
        case .bmp: return "com.microsoft.bmp"
        case .jp2: return "public.jpeg-2000"
        case .webp: return "org.webmproject.webp"
        case .avif: return "public.avif"
        case .pdf: return "com.adobe.pdf"
        }
    }
    var hasQuality: Bool { [.jpg, .heic, .jp2, .webp, .avif].contains(self) }
    var needsOpaque: Bool { [.jpg, .bmp].contains(self) }

    /// Only the formats this version of macOS can really write.
    static let available: [OutputFormat] = {
        let ids = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
        return allCases.filter { ids.contains($0.uti) }
    }()

    static func from(_ ext: String) -> OutputFormat? {
        let e = ext.lowercased()
        let alias = ["jpeg": "jpg", "jpe": "jpg", "tif": "tiff", "heif": "heic", "j2k": "jp2"][e] ?? e
        return OutputFormat(rawValue: alias).flatMap { available.contains($0) ? $0 : nil }
    }
}

enum Saver {
    static func save(_ image: CGImage, to url: URL, format: OutputFormat, quality: Double = 0.9,
                     properties: [CFString: Any] = [:], keepMetadata: Bool = true) throws {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, format.uti as CFString, 1, nil) else {
            throw AppError(T("macOS เครื่องนี้เขียนไฟล์ \(format.rawValue.uppercased()) ไม่ได้", "This version of macOS cannot write \(format.rawValue.uppercased()) files"))
        }
        var p: [CFString: Any] = [:]
        if keepMetadata {
            for k in [kCGImagePropertyExifDictionary, kCGImagePropertyGPSDictionary,
                      kCGImagePropertyIPTCDictionary, kCGImagePropertyTIFFDictionary,
                      kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
                if let v = properties[k] { p[k] = v }
            }
            // Pixels are already upright, so stale orientation and size tags must go.
            if var t = p[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                t[kCGImagePropertyTIFFOrientation] = nil
                t[kCGImagePropertyTIFFCompression] = nil
                p[kCGImagePropertyTIFFDictionary] = t
            }
            if var e = p[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                e[kCGImagePropertyExifPixelXDimension] = image.width
                e[kCGImagePropertyExifPixelYDimension] = image.height
                p[kCGImagePropertyExifDictionary] = e
            }
        }
        p[kCGImagePropertyOrientation] = 1
        if format.hasQuality { p[kCGImageDestinationLossyCompressionQuality] = quality }
        let out = format.needsOpaque && Ops.hasAlpha(image) ? try Ops.flattened(image) : image
        CGImageDestinationAddImage(dest, out, p as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { throw AppError(T("บันทึกไม่สำเร็จ: \(url.lastPathComponent)", "Could not save: \(url.lastPathComponent)")) }
        try write(data as Data, to: url)
    }

    /// Never leaves a half-written file. In the sandbox a lone opened file may be replaced only through
    /// the system's replacement folder, so that is the second attempt.
    static func write(_ data: Data, to url: URL) throws {
        do { try data.write(to: url, options: .atomic) } catch {
            let fm = FileManager.default
            guard fm.fileExists(atPath: url.path),
                  let dir = try? fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: url, create: true) else { throw error }
            defer { try? fm.removeItem(at: dir) }
            let tmp = dir.appendingPathComponent(url.lastPathComponent)
            try data.write(to: tmp)
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
        }
    }

    /// Adds " (2)", " (3)"… until the name is free.
    static func uniqueURL(_ url: URL, taken: Set<String> = []) -> URL {
        func used(_ u: URL) -> Bool {
            taken.contains(u.path.lowercased()) || FileManager.default.fileExists(atPath: u.path)
        }
        guard used(url) else { return url }
        let dir = url.deletingLastPathComponent(), base = url.deletingPathExtension().lastPathComponent
        var i = 2
        while true {
            let u = dir.appendingPathComponent("\(base) (\(i))").appendingPathExtension(url.pathExtension)
            if !used(u) { return u }
            i += 1
        }
    }
}

// MARK: - Editing

enum ResizeSpec {
    case none, percent(Double), longEdge(Int), width(Int), height(Int), exact(Int, Int)

    func target(_ w: Int, _ h: Int) -> (Int, Int) {
        func scaled(_ k: Double) -> (Int, Int) {
            (max(1, Int((Double(w) * k).rounded())), max(1, Int((Double(h) * k).rounded())))
        }
        switch self {
        case .none: return (w, h)
        case .percent(let p): return scaled(p / 100)
        case .longEdge(let n): return scaled(Double(n) / Double(max(w, h)))
        case .width(let n): return scaled(Double(n) / Double(w))
        case .height(let n): return scaled(Double(n) / Double(h))
        case .exact(let a, let b): return (max(1, a), max(1, b))
        }
    }
}

struct Adjustments {
    var brightness = 0.0, contrast = 1.0, saturation = 1.0, gamma = 1.0, warmth = 0.0
}

enum Effect: String, CaseIterable {
    case gray, negative, sepia, sharpen, blur, pixelate, noise, vignette, auto, redEye
    var name: String {
        switch self {
        case .gray: return T("ขาวดำ", "Black & White")
        case .negative: return T("กลับสี (Negative)", "Negative")
        case .sepia: return T("ซีเปีย", "Sepia")
        case .sharpen: return T("เพิ่มความคม", "Sharpen")
        case .blur: return T("เบลอ", "Blur")
        case .pixelate: return T("โมเสก", "Pixelate")
        case .noise: return T("ลดจุดรบกวน", "Reduce Noise")
        case .vignette: return T("ขอบมืด", "Vignette")
        case .auto: return T("ปรับสีอัตโนมัติ", "Auto Adjust Colors")
        case .redEye: return T("ลบตาแดง", "Remove Red Eye")
        }
    }
}

enum Ops {
    static let ci = CIContext()
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    static func hasAlpha(_ i: CGImage) -> Bool {
        ![.none, .noneSkipFirst, .noneSkipLast].contains(i.alphaInfo)
    }
    static func space(_ i: CGImage) -> CGColorSpace {
        if let s = i.colorSpace, s.model == .rgb, s.supportsOutput { return s }
        return sRGB
    }
    static func context(_ w: Int, _ h: Int, _ s: CGColorSpace = sRGB) throws -> CGContext {
        guard w > 0, h > 0, w <= 60000, h <= 60000, w * h <= 600_000_000,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: s,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw AppError(T("ขนาดรูป \(w) × \(h) ใหญ่เกินไป", "A picture of \(w) × \(h) is too large"))
        }
        c.interpolationQuality = .high
        return c
    }
    static func flattened(_ i: CGImage) throws -> CGImage {
        guard let c = CGContext(data: nil, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: space(i), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw AppError(T("หน่วยความจำไม่พอ", "Not enough memory"))
        }
        let r = CGRect(x: 0, y: 0, width: i.width, height: i.height)
        c.setFillColor(.white); c.fill(r); c.draw(i, in: r)
        return c.makeImage()!
    }

    static func render(_ image: CIImage, like src: CGImage) -> CGImage? {
        ci.createCGImage(image, from: image.extent.integral, format: .RGBA8, colorSpace: space(src))
    }
    static func oriented(_ i: CGImage, _ o: CGImagePropertyOrientation) -> CGImage {
        // Drawn with Core Graphics: Core Image re-decodes JPEG-backed pictures and shifts their colours slightly.
        let t = Turn(exif: Int(o.rawValue)), w = CGFloat(i.width), h = CGFloat(i.height)
        let W = t.transpose ? h : w, H = t.transpose ? w : h
        guard let c = try? context(Int(W), Int(H), space(i)) else { return i }
        var m = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)            // to top-left coordinates
        if t.transpose { m = m.concatenating(CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)) }
        if t.flipH { m = m.concatenating(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: W, ty: 0)) }
        if t.flipV { m = m.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: H)) }
        m = m.concatenating(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: H))    // and back
        c.interpolationQuality = .none
        c.concatenate(m)
        c.draw(i, in: CGRect(x: 0, y: 0, width: w, height: h))
        return c.makeImage() ?? i
    }
    static func resize(_ i: CGImage, _ size: (Int, Int)) -> CGImage? {
        guard let c = try? context(size.0, size.1, space(i)) else { return nil }
        c.draw(i, in: CGRect(x: 0, y: 0, width: size.0, height: size.1))
        return c.makeImage()
    }
    /// Clockwise rotation by any angle; the canvas grows to fit.
    static func rotate(_ i: CGImage, degrees: Double, background: NSColor) throws -> CGImage {
        let a = -degrees * .pi / 180, w = Double(i.width), h = Double(i.height)
        let nw = Int((abs(w * cos(a)) + abs(h * sin(a))).rounded(.up))
        let nh = Int((abs(w * sin(a)) + abs(h * cos(a))).rounded(.up))
        let c = try context(nw, nh, space(i))
        c.setFillColor(background.cgColor)
        c.fill(CGRect(x: 0, y: 0, width: nw, height: nh))
        c.translateBy(x: Double(nw) / 2, y: Double(nh) / 2)
        c.rotate(by: a)
        c.draw(i, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        return c.makeImage()!
    }
    /// Positive values add a border, measured in pixels.
    static func addBorder(_ i: CGImage, _ n: Int, color: NSColor) throws -> CGImage {
        let c = try context(i.width + 2 * n, i.height + 2 * n, space(i))
        c.setFillColor(color.cgColor)
        c.fill(CGRect(x: 0, y: 0, width: i.width + 2 * n, height: i.height + 2 * n))
        c.draw(i, in: CGRect(x: n, y: n, width: i.width, height: i.height))
        return c.makeImage()!
    }

    static func adjust(_ i: CGImage, _ a: Adjustments, in sel: CGRect? = nil) -> CGImage? {
        apply(i, in: sel) { img in
            var o = img.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: a.brightness, kCIInputContrastKey: a.contrast, kCIInputSaturationKey: a.saturation])
            if a.gamma != 1 { o = o.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1 / a.gamma]) }
            if a.warmth != 0 {
                o = o.applyingFilter("CITemperatureAndTint", parameters: [
                    "inputNeutral": CIVector(x: 6500 + a.warmth * 25, y: 0), "inputTargetNeutral": CIVector(x: 6500, y: 0)])
            }
            return o
        }
    }

    static func effect(_ i: CGImage, _ e: Effect, amount: Double = 1, in sel: CGRect? = nil) -> CGImage? {
        apply(i, in: sel) { img in
            let long = max(img.extent.width, img.extent.height)
            switch e {
            case .gray: return img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0])
            case .negative: return img.applyingFilter("CIColorInvert")
            case .sepia: return img.applyingFilter("CISepiaTone", parameters: [kCIInputIntensityKey: 0.9])
            case .sharpen: return img.applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 2, kCIInputIntensityKey: 0.6 * amount])
            case .blur: return img.clampedToExtent().applyingGaussianBlur(sigma: max(1.5, long / 300) * amount)
            case .pixelate:
                return img.clampedToExtent().applyingFilter("CIPixellate", parameters: [
                    kCIInputScaleKey: max(6, long / 25) * amount,
                    kCIInputCenterKey: CIVector(x: img.extent.midX, y: img.extent.midY)])
            case .noise: return img.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.03, "inputSharpness": 0.4])
            case .vignette:
                return img.applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 1.2, kCIInputRadiusKey: 2])
            case .auto, .redEye:
                let opts: [CIImageAutoAdjustmentOption: Any] = e == .auto ? [.redEye: false] : [.enhance: false]
                return img.autoAdjustmentFilters(options: opts).reduce(img) { acc, f in
                    f.setValue(acc, forKey: kCIInputImageKey)
                    return f.outputImage ?? acc
                }
            }
        }
    }

    /// Runs a filter on the whole picture, or on the selection only (top-left pixel coordinates).
    private static func apply(_ i: CGImage, in sel: CGRect?, _ f: (CIImage) -> CIImage) -> CGImage? {
        let base = CIImage(cgImage: i)
        guard let s = sel else { return render(f(base).cropped(to: base.extent), like: i) }
        let r = CGRect(x: s.minX, y: CGFloat(i.height) - s.maxY, width: s.width, height: s.height)
        let part = f(base.cropped(to: r)).cropped(to: r)
        return render(part.composited(over: base).cropped(to: base.extent), like: i)
    }

    /// `at` is the top-left corner of the text, in top-left pixel coordinates.
    static func drawText(_ i: CGImage, _ text: String, font: NSFont, color: NSColor, shadow: Bool,
                         place: (CGSize) -> CGPoint) throws -> CGImage {
        let c = try context(i.width, i.height, space(i))
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        var attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        if shadow {
            let s = NSShadow()
            s.shadowColor = NSColor.black.withAlphaComponent(0.7)
            s.shadowBlurRadius = font.pointSize / 10
            s.shadowOffset = NSSize(width: 0, height: -font.pointSize / 25)
            attrs[.shadow] = s
        }
        let str = NSAttributedString(string: text, attributes: attrs)
        let size = str.size(), p = place(size)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        str.draw(in: CGRect(x: p.x, y: CGFloat(i.height) - p.y - size.height, width: ceil(size.width) + 2, height: ceil(size.height)))
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()!
    }
}
