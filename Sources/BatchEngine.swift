import AppKit
import ImageIO

struct BatchJob {
    enum Mode: Int { case convert, renameOnly }
    var mode = Mode.convert
    var files: [URL] = []
    var outputDir: URL?              // nil = next to each original
    var format: OutputFormat?        // nil = same as the original
    var quality = 0.9
    var resize = ResizeSpec.none
    var neverEnlarge = true
    var rotate = 0                   // 0, 90, 180, 270 clockwise
    var effect: Effect?
    var keepMetadata = true
    var losslessJPEG = false         // JPG → JPG without resizing or effects is not recompressed
    var pattern = "$N"
    var startNumber = 1

    /// $N original name, $D date taken, $W/$H output size, ### running number.
    static func expand(_ pattern: String, url: URL, number: Int, size: (Int, Int)?, date: String?) -> String {
        var out = "", chars = Array(pattern)[...]
        while let c = chars.first {
            if c == "#" {
                let run = chars.prefix { $0 == "#" }.count
                let s = String(number)
                out += String(repeating: "0", count: max(0, run - s.count)) + s
                chars = chars.dropFirst(run)
            } else if c == "$", let k = chars.dropFirst().first, "NDWH".contains(k) {
                switch k {
                case "N": out += url.deletingPathExtension().lastPathComponent
                case "D": out += date ?? "nodate"
                case "W": out += size.map { String($0.0) } ?? ""
                default: out += size.map { String($0.1) } ?? ""
                }
                chars = chars.dropFirst(2)
            } else { out.append(c); chars = chars.dropFirst() }
        }
        out = out.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        while out.hasPrefix(".") { out.removeFirst() }
        return out.isEmpty ? url.deletingPathExtension().lastPathComponent : out
    }

    static func header(_ url: URL) -> (size: (Int, Int)?, date: String?) {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any] else { return (nil, nil) }
        var size: (Int, Int)?
        if let w = p[kCGImagePropertyPixelWidth] as? Int, let h = p[kCGImagePropertyPixelHeight] as? Int {
            size = (p[kCGImagePropertyOrientation] as? Int ?? 1) >= 5 ? (h, w) : (w, h)
        }
        let exif = p[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let raw = exif?[kCGImagePropertyExifDateTimeOriginal] as? String
        return (size, raw.map { String($0.prefix(10)).replacingOccurrences(of: ":", with: "-") })
    }

    struct Result { var done: [(URL, URL)] = []; var failed: [(URL, String)] = []; var cancelled = false }

    func run(progress: (Int) -> Bool) -> Result { mode == .convert ? convert(progress) : rename(progress) }

    private func convert(_ progress: (Int) -> Bool) -> Result {
        var r = Result()
        for (i, url) in files.enumerated() {
            guard progress(i) else { r.cancelled = true; break }
            autoreleasepool {
                do {
                    if try copyLossless(url, i, &r) { return }
                    let loaded = try Loader.load(url)
                    var img = loaded.image
                    if rotate != 0 { img = Ops.oriented(img, rotate == 90 ? .right : rotate == 180 ? .down : .left) }
                    let t = resize.target(img.width, img.height)
                    let grows = t.0 > img.width || t.1 > img.height
                    if t != (img.width, img.height), !(grows && neverEnlarge) {
                        guard let x = Ops.resize(img, t) else { throw AppError(T("ย่อรูปไม่สำเร็จ", "The picture could not be resized")) }
                        img = x
                    }
                    if let e = effect {
                        guard let x = Ops.effect(img, e) else { throw AppError(T("ใส่เอฟเฟกต์ไม่สำเร็จ", "The effect could not be applied")) }
                        img = x
                    }
                    let f = format ?? OutputFormat.from(url.pathExtension) ?? .jpg
                    let date = pattern.contains("$D") ? Self.header(url).date : nil
                    let name = Self.expand(pattern, url: url, number: startNumber + i, size: (img.width, img.height), date: date)
                    let dir = outputDir ?? url.deletingLastPathComponent()
                    // Originals and existing files are never overwritten.
                    let out = Saver.uniqueURL(dir.appendingPathComponent(name + "." + f.rawValue))
                    try Saver.save(img, to: out, format: f, quality: quality, properties: loaded.properties, keepMetadata: keepMetadata)
                    r.done.append((url, out))
                } catch { r.failed.append((url, error.localizedDescription)) }
            }
        }
        return r
    }

    private func copyLossless(_ url: URL, _ i: Int, _ r: inout Result) throws -> Bool {
        guard losslessJPEG, LosslessJPEG.isJPEG(url), format == nil || format == .jpg, effect == nil else { return false }
        if case .none = resize {} else { return false }
        let turn: Turn = [90: .right, 180: .half, 270: .left][rotate] ?? .none
        let data = try LosslessJPEG.turned(Data(contentsOf: url), turn, stripMetadata: !keepMetadata).data
        var h = Self.header(url)
        if turn.transpose, let s = h.size { h.size = (s.1, s.0) }
        let name = Self.expand(pattern, url: url, number: startNumber + i, size: h.size, date: h.date)
        let out = Saver.uniqueURL((outputDir ?? url.deletingLastPathComponent()).appendingPathComponent(name + ".jpg"))
        try Saver.write(data, to: out)
        r.done.append((url, out))
        return true
    }

    /// Two passes through temporary names, so swaps like 1→2, 2→1 work.
    private func rename(_ progress: (Int) -> Bool) -> Result {
        var r = Result()
        let fm = FileManager.default
        let sources = Set(files.map { $0.path.lowercased() })
        var claimed = Set<String>(), plan: [(from: URL, to: URL)] = []
        for (i, url) in files.enumerated() {
            let needs = pattern.contains("$D") || pattern.contains("$W") || pattern.contains("$H")
            let h = needs ? Self.header(url) : (nil, nil)
            let name = Self.expand(pattern, url: url, number: startNumber + i, size: h.0, date: h.1)
            let dir = url.deletingLastPathComponent()
            func candidate(_ n: Int) -> URL {
                let u = dir.appendingPathComponent(n == 1 ? name : "\(name) (\(n))")
                return url.pathExtension.isEmpty ? u : u.appendingPathExtension(url.pathExtension)
            }
            var n = 1
            while true {
                let p = candidate(n).path
                if !claimed.contains(p.lowercased()),
                   sources.contains(p.lowercased()) || !fm.fileExists(atPath: p) { break }
                n += 1
            }
            claimed.insert(candidate(n).path.lowercased())
            plan.append((url, candidate(n)))
        }
        guard progress(0) else { r.cancelled = true; return r }
        var staged: [(from: URL, temp: URL, to: URL)] = []
        for (from, to) in plan where from.path != to.path {
            let temp = from.deletingLastPathComponent().appendingPathComponent(".chiffon-" + UUID().uuidString)
            do { try fm.moveItem(at: from, to: temp); staged.append((from, temp, to)) }
            catch { r.failed.append((from, error.localizedDescription)) }
        }
        for (from, temp, to) in staged {
            do { try fm.moveItem(at: temp, to: to); r.done.append((from, to)) }
            catch {
                // A file that failed to move earlier may still hold this name; put this one somewhere visible.
                let back = Saver.uniqueURL(from)
                try? fm.moveItem(at: temp, to: back)
                r.failed.append((from, error.localizedDescription))
            }
        }
        return r
    }
}
