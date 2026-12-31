import Foundation

/// A rotation or mirror: transpose first, then flip. Matches the eight EXIF orientations.
struct Turn: Equatable {
    var transpose = false, flipH = false, flipV = false
    static let none = Turn()
    static let right = Turn(transpose: true, flipH: true), left = Turn(transpose: true, flipV: true)
    static let half = Turn(flipH: true, flipV: true), mirrorH = Turn(flipH: true), mirrorV = Turn(flipV: true)
    private static let table: [Turn] = [none, mirrorH, half, mirrorV, Turn(transpose: true), right,
                                        Turn(transpose: true, flipH: true, flipV: true), left]

    init(transpose: Bool = false, flipH: Bool = false, flipV: Bool = false) {
        self.transpose = transpose; self.flipH = flipH; self.flipV = flipV
    }
    init(exif: Int) { self = (1...8).contains(exif) ? Turn.table[exif - 1] : .none }
    var exif: Int { Turn.table.firstIndex(of: self)! + 1 }

    func then(_ n: Turn) -> Turn {
        let h = n.transpose ? flipV : flipH, v = n.transpose ? flipH : flipV
        return Turn(transpose: transpose != n.transpose, flipH: h != n.flipH, flipV: v != n.flipV)
    }
}

/// Rotates, mirrors and crops JPEG files by rearranging their stored DCT blocks. Nothing is recompressed.
enum LosslessJPEG {
    enum Method { case blocks, tag }

    static func isJPEG(_ u: URL) -> Bool { ["jpg", "jpeg", "jpe"].contains(u.pathExtension.lowercased()) }

    /// `turn` is relative to the picture as displayed. When the size does not divide into whole blocks,
    /// the picture data stays as it is and only the EXIF orientation changes, so no edge is ever lost.
    static func turned(_ data: Data, _ turn: Turn, stripMetadata: Bool = false) throws -> (data: Data, method: Method) {
        let f = try JPEGFile(data)
        var segs = f.segments
        let total = Turn(exif: Metadata.orientation(segs)).then(turn)
        let mw = 8 * (total.transpose ? f.vMax : f.hMax), mh = 8 * (total.transpose ? f.hMax : f.vMax)
        let w = total.transpose ? f.height : f.width, h = total.transpose ? f.width : f.height
        let fits = (!total.flipH || w % mw == 0) && (!total.flipV || h % mh == 0)
        if stripMetadata { segs = Metadata.stripped(segs) }

        if total != .none, !fits || f.hasExtraImages {
            if stripMetadata, f.hasExtraImages { throw AppError(T("ไฟล์นี้มีรูปซ้อนอยู่ข้างใน (เช่น HDR) จึงลบข้อมูลกล้องแบบไม่บีบอัดใหม่ไม่ได้", "this file has another picture inside (such as HDR), so its camera data cannot be removed losslessly")) }
            guard try Metadata.setOrientation(&segs, total.exif, mayGrow: !f.hasExtraImages) else {
                throw AppError(T("ไฟล์นี้หมุนแบบไม่เสียคุณภาพไม่ได้", "this file cannot be rotated losslessly"))
            }
            return (f.withSegments(segs), .tag)
        }
        if total == .none {
            // Already upright: copy the picture data untouched.
            if stripMetadata, f.hasExtraImages { throw AppError(T("ไฟล์นี้มีรูปซ้อนอยู่ข้างใน (เช่น HDR) จึงลบข้อมูลกล้องแบบไม่บีบอัดใหม่ไม่ได้", "this file has another picture inside (such as HDR), so its camera data cannot be removed losslessly")) }
            if Metadata.orientation(segs) != 1 { _ = try Metadata.setOrientation(&segs, 1, mayGrow: false) }
            return (f.withSegments(segs), .blocks)
        }
        let out = try f.decode().turned(total)
        _ = try Metadata.setOrientation(&segs, 1, mayGrow: false)
        Metadata.pictureChanged(&segs, width: out.width, height: out.height)
        return (try encodeChecked(out, segs), .blocks)
    }

    /// `rect` is in displayed pixels, origin top-left. Two of its sides may move outward by up to 15 pixels to meet the block grid.
    static func cropped(_ data: Data, _ rect: CGRect) throws -> Data {
        let f = try JPEGFile(data)
        if f.hasExtraImages { throw AppError(T("ไฟล์นี้มีรูปซ้อนอยู่ข้างใน (เช่น HDR) จึงครอปแบบไม่เสียคุณภาพไม่ได้", "this file has another picture inside (such as HDR), so it cannot be cropped losslessly")) }
        var segs = f.segments
        let t = Turn(exif: Metadata.orientation(segs))
        let W = t.transpose ? f.height : f.width, H = t.transpose ? f.width : f.height
        // Displayed rectangle → rectangle in the stored, unturned picture.
        var (x0, y0, x1, y1) = (max(0, Int(rect.minX)), max(0, Int(rect.minY)), min(W, Int(rect.maxX)), min(H, Int(rect.maxY)))
        if t.flipH { (x0, x1) = (W - x1, W - x0) }
        if t.flipV { (y0, y1) = (H - y1, H - y0) }
        if t.transpose { (x0, y0, x1, y1) = (y0, x0, y1, x1) }
        guard x1 > x0, y1 > y0 else { throw AppError(T("พื้นที่ที่เลือกว่างเปล่า", "the selected area is empty")) }
        x0 -= x0 % (8 * f.hMax); y0 -= y0 % (8 * f.vMax)
        let out = try f.decode().cropped(x0, y0, x1 - x0, y1 - y0)
        Metadata.pictureChanged(&segs, width: out.width, height: out.height)
        return try encodeChecked(out, segs)
    }

    /// Reads the result back and compares every coefficient before anyone is allowed to save it.
    private static func encodeChecked(_ p: Coefficients, _ segs: [JPEGFile.Segment]) throws -> Data {
        let data = try p.encoded(segs)
        let back = try JPEGFile(data).decode()
        guard back.sameCoefficients(as: p) else { throw AppError(T("ตรวจทานผลลัพธ์แล้วไม่ตรงกับต้นฉบับ จึงไม่บันทึก", "the result did not match the original when checked, so it was not saved")) }
        return data
    }
}

// MARK: - File structure

private let zigzag: [Int] = [0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5, 12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63]

private func damaged() -> AppError { AppError(T("ข้อมูลในไฟล์ JPG เสียหายหรือไม่ครบ", "the JPG data is damaged or incomplete")) }
private func be16(_ b: [UInt8], _ i: Int) -> Int { Int(b[i]) << 8 | Int(b[i + 1]) }

struct JPEGFile {
    struct Segment { var marker: UInt8; var body: [UInt8] }     // APPn and COM only
    struct Component { var id: UInt8; var h: Int, v: Int, tq: Int }

    let bytes: [UInt8]
    private(set) var segments: [Segment] = []
    private(set) var width = 0, height = 0, progressive = false
    private(set) var components: [Component] = []
    private(set) var hMax = 1, vMax = 1
    private(set) var hasExtraImages = false
    private var bodyStart = 0                                   // first byte after the leading APPn/COM block

    init(_ d: Data) throws {
        bytes = [UInt8](d)
        guard bytes.count > 4, bytes[0] == 0xFF, bytes[1] == 0xD8 else { throw AppError(T("ไฟล์นี้ไม่ใช่ JPG จริง", "this file is not really a JPG")) }
        var i = 2, leading = true
        while true {
            let start = i
            guard let (m, body, next) = try JPEGFile.segment(bytes, i) else { throw damaged() }
            i = next
            if (0xE0...0xEF).contains(m) || m == 0xFE {
                guard leading else { throw AppError(T("โครงสร้าง JPG แบบนี้ยังไม่รองรับ", "this JPG structure is not supported yet")) }
                let s = Array(bytes[body])
                segments.append(Segment(marker: m, body: s))
                if m == 0xE2, s.starts(with: Array("MPF\0".utf8)) { hasExtraImages = true }
                continue
            }
            if leading { leading = false; bodyStart = start }
            switch m {
            case 0xC0, 0xC1, 0xC2:
                let b = Array(bytes[body])
                guard b.count >= 6, b[0] == 8 else { throw AppError(T("รองรับเฉพาะ JPG แบบ 8 บิต", "only 8-bit JPG files are supported")) }
                height = be16(b, 1); width = be16(b, 3); progressive = m == 0xC2
                let n = Int(b[5])
                guard width > 0, height > 0, (1...4).contains(n), b.count >= 6 + 3 * n else { throw damaged() }
                for k in 0..<n {
                    let hv = Int(b[7 + 3 * k])
                    var c = Component(id: b[6 + 3 * k], h: hv >> 4, v: hv & 15, tq: Int(b[8 + 3 * k]))
                    guard (1...4).contains(c.h), (1...4).contains(c.v), c.tq < 4 else { throw damaged() }
                    if n == 1 { c.h = 1; c.v = 1 }              // a lone component is never subsampled
                    components.append(c)
                }
                hMax = components.map(\.h).max()!; vMax = components.map(\.v).max()!
            case 0xC3, 0xC5...0xC7, 0xC9...0xCB, 0xCD...0xCF: throw AppError(T("JPG ชนิดพิเศษนี้ยังไม่รองรับ", "this special kind of JPG is not supported yet"))
            case 0xDA:
                guard !components.isEmpty else { throw damaged() }
                return
            case 0xD9: throw damaged()
            default: break
            }
        }
    }

    /// Reads the marker segment at `i`.
    static func segment(_ b: [UInt8], _ start: Int) throws -> (UInt8, Range<Int>, Int)? {
        var i = start
        guard i + 1 < b.count, b[i] == 0xFF else { return nil }
        while i < b.count, b[i] == 0xFF { i += 1 }
        guard i < b.count else { return nil }
        let m = b[i]; i += 1
        if m == 0xD9 { return (m, i..<i, i) }
        guard i + 1 < b.count else { return nil }
        let n = be16(b, i)
        guard n >= 2, i + n <= b.count else { return nil }
        return (m, (i + 2)..<(i + n), i + n)
    }

    /// The same file with other metadata; all picture bytes are copied as they are.
    func withSegments(_ s: [Segment]) -> Data {
        var out = Data([0xFF, 0xD8])
        for x in s { out.append(contentsOf: [0xFF, x.marker, UInt8((x.body.count + 2) >> 8), UInt8((x.body.count + 2) & 255)]); out.append(contentsOf: x.body) }
        out.append(contentsOf: bytes[bodyStart...])
        return out
    }

    // MARK: Entropy decoding

    func decode() throws -> Coefficients {
        let out = Coefficients(width, height, components)
        var quant = [[UInt16]?](repeating: nil, count: 4)
        var dc = [[UInt16]?](repeating: nil, count: 4), ac = dc
        var restart = 0, i = bodyStart, scans = 0
        loop: while true {
            guard let (m, r, next) = try JPEGFile.segment(bytes, i) else { throw damaged() }
            i = next
            var p = r.lowerBound
            switch m {
            case 0xD9: break loop
            case 0xDB:
                while p < r.upperBound {
                    let wide = bytes[p] >> 4 != 0, t = Int(bytes[p] & 15); p += 1
                    guard t < 4, p + (wide ? 128 : 64) <= r.upperBound else { throw damaged() }
                    var q = [UInt16](repeating: 0, count: 64)
                    for k in 0..<64 { q[zigzag[k]] = wide ? UInt16(be16(bytes, p + 2 * k)) : UInt16(bytes[p + k]) }
                    p += wide ? 128 : 64
                    quant[t] = q
                }
            case 0xC4:
                while p < r.upperBound {
                    guard p + 17 <= r.upperBound else { throw damaged() }
                    let id = bytes[p], counts = bytes[(p + 1)..<(p + 17)].map(Int.init), n = counts.reduce(0, +)
                    p += 17
                    guard id & 15 < 4, id >> 4 < 2, p + n <= r.upperBound else { throw damaged() }
                    let t = try JPEGFile.lookup(counts, Array(bytes[p..<(p + n)]))
                    if id >> 4 == 0 { dc[Int(id & 15)] = t } else { ac[Int(id & 15)] = t }
                    p += n
                }
            case 0xDD:
                guard r.count >= 2 else { throw damaged() }
                restart = be16(bytes, p)
            case 0xDC: throw AppError(T("โครงสร้าง JPG แบบนี้ยังไม่รองรับ", "this JPG structure is not supported yet"))
            case 0xDA:
                let n = Int(bytes[p])
                guard (1...4).contains(n), r.count >= 4 + 2 * n else { throw damaged() }
                var which: [(c: Int, dc: Int, ac: Int)] = []
                for k in 0..<n {
                    let id = bytes[p + 1 + 2 * k], t = bytes[p + 2 + 2 * k]
                    guard let c = components.firstIndex(where: { $0.id == id }), t >> 4 < 4, t & 15 < 4 else { throw damaged() }
                    which.append((c, Int(t >> 4), Int(t & 15)))
                    if out.planes[c].quant.isEmpty {
                        guard let q = quant[components[c].tq] else { throw damaged() }
                        out.planes[c].quant = q
                    }
                }
                let ss = Int(bytes[p + 1 + 2 * n]), se = Int(bytes[p + 2 + 2 * n]), a = bytes[p + 3 + 2 * n]
                let scan = Scan(ss: progressive ? ss : 0, se: progressive ? se : 63, high: progressive ? Int(a >> 4) : 0, low: progressive ? Int(a & 15) : 0)
                guard scan.se < 64, scan.ss <= scan.se, scan.low < 14, scan.ss == 0 || n == 1, !progressive || scan.ss > 0 || scan.se == 0 else { throw damaged() }
                i = try bytes.withUnsafeBufferPointer { try decodeScan($0, i, scan, which, dc, ac, restart, out) }
                scans += 1
            default: break
            }
        }
        guard scans > 0, out.planes.allSatisfy({ !$0.quant.isEmpty }) else { throw damaged() }
        return out
    }

    private struct Scan { let ss: Int, se: Int, high: Int, low: Int }

    /// Every 16-bit prefix → code length << 8 | symbol.
    private static func lookup(_ counts: [Int], _ symbols: [UInt8]) throws -> [UInt16] {
        var t = [UInt16](repeating: 0, count: 65536), code = 0, k = 0
        for len in 1...16 {
            for _ in 0..<counts[len - 1] {
                let first = code << (16 - len), n = 1 << (16 - len)
                guard first + n <= 65536 else { throw damaged() }
                for j in first..<(first + n) { t[j] = UInt16(len) << 8 | UInt16(symbols[k]) }
                code += 1; k += 1
            }
            code <<= 1
        }
        return t
    }

    private func decodeScan(_ b: UnsafeBufferPointer<UInt8>, _ start: Int, _ s: Scan, _ which: [(c: Int, dc: Int, ac: Int)],
                            _ dcT: [[UInt16]?], _ acT: [[UInt16]?], _ restart: Int, _ out: Coefficients) throws -> Int {
        var r = BitReader(b, start)
        var pred = [Int](repeating: 0, count: 4), eob = 0
        let empty = [UInt16](repeating: 0, count: 65536)        // length 0 = invalid code
        let dcs = which.map { dcT[$0.dc] ?? empty }, acs = which.map { acT[$0.ac] ?? empty }
        let zz = zigzag

        func block(_ q: UnsafeMutablePointer<Int16>, _ k0: Int) throws {
            var k = s.ss
            if s.high == 0 {
                if k == 0 {
                    let n = try r.symbol(dcs[k0])
                    guard n < 16 else { throw damaged() }
                    pred[k0] += r.signed(n)
                    guard abs(pred[k0]) < 32768 >> s.low else { throw damaged() }
                    q[0] = Int16(pred[k0] << s.low)
                    k = 1
                }
                if s.se == 0 { return }
                if eob > 0 { eob -= 1; return }
                while k <= s.se {
                    let x = try r.symbol(acs[k0]), run = x >> 4, n = x & 15
                    if n == 0 {
                        if run == 15 { k += 16; continue }
                        if progressive { eob = (1 << run) - 1 + r.bits(run) }
                        else if run != 0 { throw damaged() }
                        break
                    }
                    k += run
                    guard k <= s.se else { throw damaged() }
                    let v = r.signed(n) << s.low
                    guard abs(v) < 32768 else { throw damaged() }
                    q[zz[k]] = Int16(v)
                    k += 1
                }
                return
            }
            // Refinement scans add one more bit of precision.
            let one = Int16(1 << s.low)
            if k == 0 { if r.bits(1) == 1 { q[0] |= one }; return }
            func refine(_ p: Int) { if r.bits(1) == 1, q[p] & one == 0 { q[p] += q[p] > 0 ? one : -one } }
            if eob == 0 {
                while k <= s.se {
                    let x = try r.symbol(acs[k0]), n = x & 15
                    var run = x >> 4, v: Int16 = 0
                    if n == 0 {
                        if run < 15 { eob = (1 << run) + r.bits(run); break }
                    } else {
                        guard n == 1 else { throw damaged() }
                        v = r.bits(1) == 1 ? one : -one
                    }
                    while k <= s.se {
                        let p = zz[k]
                        if q[p] != 0 { refine(p) }
                        else if run == 0 { if v != 0 { q[p] = v }; k += 1; break }
                        else { run -= 1 }
                        k += 1
                    }
                }
            }
            if eob > 0 {
                while k <= s.se { if q[zz[k]] != 0 { refine(zz[k]) }; k += 1 }
                eob -= 1
            }
        }

        let single = which.count == 1, first = out.planes[which[0].c]
        let nx = single ? first.realW : out.mcusX, ny = single ? first.realH : out.mcusY
        var left = restart
        for y in 0..<ny {
            for x in 0..<nx {
                if restart > 0, left == 0 {
                    try r.restart()
                    pred = [0, 0, 0, 0]; eob = 0; left = restart
                }
                left -= 1
                if single { try block(first.block(x, y), 0) } else {
                    for (k, w) in which.enumerated() {
                        let p = out.planes[w.c]
                        for v in 0..<p.v { for h in 0..<p.h { try block(p.block(x * p.h + h, y * p.v + v), k) } }
                    }
                }
            }
            if r.overrun { throw damaged() }
        }
        return try r.finish()
    }
}

private struct BitReader {
    let b: UnsafeBufferPointer<UInt8>
    var i: Int, acc: UInt64 = 0, have = 0, padding = 0
    init(_ b: UnsafeBufferPointer<UInt8>, _ i: Int) { self.b = b; self.i = i }

    /// True once bits beyond the end of the data were really used.
    var overrun: Bool { padding > have }

    mutating func fill() {
        while have <= 48 {
            var x: UInt8 = 0
            if i < b.count, b[i] != 0xFF { x = b[i]; i += 1 }
            else if i + 1 < b.count, b[i + 1] == 0 { x = 0xFF; i += 2 }
            else { padding += 8 }                               // a marker: supply zeros
            acc = acc << 8 | UInt64(x); have += 8
        }
    }
    mutating func symbol(_ t: [UInt16]) throws -> Int {
        if have < 16 { fill() }
        let e = t[Int(acc >> UInt64(have - 16) & 0xFFFF)], n = Int(e >> 8)
        guard n > 0 else { throw damaged() }
        have -= n
        return Int(e & 255)
    }
    mutating func bits(_ n: Int) -> Int {
        if n == 0 { return 0 }
        if have < n { fill() }
        have -= n
        return Int(acc >> UInt64(have) & (1 << UInt64(n) - 1))
    }
    mutating func signed(_ n: Int) -> Int {
        let v = bits(n)
        return n > 0 && v < 1 << (n - 1) ? v - (1 << n) + 1 : v
    }
    /// Checks that no whole byte of picture data was left over, then returns the position of the next marker.
    mutating func finish() throws -> Int {
        fill()
        guard !overrun, have - padding < 8 else { throw damaged() }
        while i + 1 < b.count, b[i] == 0xFF, b[i + 1] == 0xFF { i += 1 }
        return i
    }
    mutating func restart() throws {
        let p = try finish()
        guard p + 1 < b.count, (0xD0...0xD7).contains(b[p + 1]) else { throw damaged() }
        i = p + 2; acc = 0; have = 0; padding = 0
    }
}

// MARK: - Coefficients

final class Coefficients {
    final class Plane {
        let id: UInt8, h: Int, v: Int
        let realW: Int, realH: Int, w: Int, hBlocks: Int        // block counts: needed, and padded to whole MCUs
        var quant: [UInt16] = []
        let data: UnsafeMutablePointer<Int16>
        var count: Int { w * hBlocks * 64 }
        init(id: UInt8, h: Int, v: Int, realW: Int, realH: Int, w: Int, hBlocks: Int) {
            (self.id, self.h, self.v, self.realW, self.realH, self.w, self.hBlocks) = (id, h, v, realW, realH, w, hBlocks)
            data = .allocate(capacity: w * hBlocks * 64)
            data.initialize(repeating: 0, count: w * hBlocks * 64)
        }
        deinit { data.deallocate() }
        @inline(__always) func block(_ x: Int, _ y: Int) -> UnsafeMutablePointer<Int16> { data + (y * w + x) * 64 }
    }
    let width: Int, height: Int, mcusX: Int, mcusY: Int
    let planes: [Plane]

    init(_ width: Int, _ height: Int, _ comps: [JPEGFile.Component]) {
        let H = comps.map(\.h).max()!, V = comps.map(\.v).max()!
        func up(_ a: Int, _ b: Int) -> Int { (a + b - 1) / b }
        let mx = up(width, 8 * H), my = up(height, 8 * V)
        (self.width, self.height, mcusX, mcusY) = (width, height, mx, my)
        planes = comps.map { Plane(id: $0.id, h: $0.h, v: $0.v, realW: up(up(width * $0.h, H), 8), realH: up(up(height * $0.v, V), 8),
                                   w: mx * $0.h, hBlocks: my * $0.v) }
    }

    func turned(_ t: Turn) -> Coefficients {
        let out = Coefficients(t.transpose ? height : width, t.transpose ? width : height,
                               planes.map { .init(id: $0.id, h: t.transpose ? $0.v : $0.h, v: t.transpose ? $0.h : $0.v, tq: 0) })
        // Mirroring a block flips the sign of its odd frequencies; transposing swaps its axes.
        var from = [Int](repeating: 0, count: 64), sign = [Int16](repeating: 1, count: 64)
        for v in 0..<8 { for u in 0..<8 {
            from[v * 8 + u] = t.transpose ? u * 8 + v : v * 8 + u
            sign[v * 8 + u] = ((t.flipH && u % 2 == 1) != (t.flipV && v % 2 == 1)) ? -1 : 1
        } }
        for (s, d) in zip(planes, out.planes) {
            d.quant = from.map { s.quant[$0] }
            for y in 0..<d.hBlocks { for x in 0..<d.w {
                let fx = t.flipH ? d.w - 1 - x : x, fy = t.flipV ? d.hBlocks - 1 - y : y
                let a = t.transpose ? s.block(fy, fx) : s.block(fx, fy), b = d.block(x, y)
                for k in 0..<64 { b[k] = a[from[k]] &* sign[k] }
            } }
        }
        return out
    }

    /// `x` and `y` must lie on the MCU grid.
    func cropped(_ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Coefficients {
        let H = planes.map(\.h).max()!, V = planes.map(\.v).max()!
        let out = Coefficients(w, h, planes.map { .init(id: $0.id, h: $0.h, v: $0.v, tq: 0) })
        for (s, d) in zip(planes, out.planes) {
            d.quant = s.quant
            for by in 0..<d.hBlocks {
                d.block(0, by).update(from: s.block(x / (8 * H) * s.h, y / (8 * V) * s.v + by), count: d.w * 64)
            }
        }
        return out
    }

    func sameCoefficients(as o: Coefficients) -> Bool {
        width == o.width && height == o.height && planes.count == o.planes.count && zip(planes, o.planes).allSatisfy {
            $0.count == $1.count && $0.h == $1.h && $0.v == $1.v && $0.quant == $1.quant && memcmp($0.data, $1.data, $0.count * 2) == 0
        }
    }

    // MARK: Entropy encoding (sequential, with Huffman tables fitted to this picture)

    func encoded(_ segs: [JPEGFile.Segment]) throws -> Data {
        var out: [UInt8] = [0xFF, 0xD8]
        func seg(_ m: UInt8, _ b: [UInt8]) { out += [0xFF, m, UInt8((b.count + 2) >> 8), UInt8((b.count + 2) & 255)] + b }
        for s in segs { seg(s.marker, s.body) }
        let wide = planes.contains { $0.quant.contains { $0 > 255 } }
        for (i, p) in planes.enumerated() {
            seg(0xDB, [UInt8(wide ? 16 + i : i)] + zigzag.flatMap { wide ? [UInt8(p.quant[$0] >> 8), UInt8(p.quant[$0] & 255)] : [UInt8(p.quant[$0])] })
        }
        func be(_ n: Int) -> [UInt8] { [UInt8(n >> 8), UInt8(n & 255)] }
        seg(wide ? 0xC1 : 0xC0, [8] + be(height) + be(width) + [UInt8(planes.count)]
            + planes.enumerated().flatMap { [$1.id, UInt8($1.h << 4 | $1.v), UInt8($0)] })

        let table = planes.indices.map { $0 == 1 || $0 == 2 ? 1 : 0 }   // colour planes share the second table
        var freq = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 4)
        walk { c, sym, _, _, isDC in freq[(isDC ? 0 : 2) + table[c]][sym] += 1 }
        var codes: [[UInt32]] = []                              // length << 16 | code
        for (i, f) in freq.enumerated() {
            guard f.contains(where: { $0 > 0 }) else { codes.append([]); continue }
            let (counts, symbols) = Coefficients.huffman(f)
            seg(0xC4, [UInt8((i >= 2 ? 16 : 0) | i & 1)] + counts.map(UInt8.init) + symbols.map(UInt8.init))
            var t = [UInt32](repeating: 0, count: 256), code: UInt32 = 0, k = 0
            for len in 1...16 {
                for _ in 0..<counts[len - 1] { t[symbols[k]] = UInt32(len) << 16 | code; code += 1; k += 1 }
                code <<= 1
            }
            codes.append(t)
        }
        seg(0xDA, [UInt8(planes.count)] + planes.enumerated().flatMap { [$1.id, UInt8(table[$0] * 17)] } + [0, 63, 0])

        var acc: UInt64 = 0, have = 0
        func put(_ v: UInt32, _ n: Int) {
            acc = acc << UInt64(n) | UInt64(v); have += n
            while have >= 8 {
                have -= 8
                let x = UInt8(truncatingIfNeeded: acc >> UInt64(have))
                out.append(x)
                if x == 0xFF { out.append(0) }
            }
        }
        walk { c, sym, value, n, isDC in
            let e = codes[(isDC ? 0 : 2) + table[c]][sym]
            put(e & 0xFFFF, Int(e >> 16))
            if n > 0 { put(UInt32(value < 0 ? value + (1 << n) - 1 : value), n) }
        }
        if have > 0 { put((1 << UInt32(8 - have)) - 1, 8 - have) }
        out += [0xFF, 0xD9]
        return Data(out)
    }

    /// Visits every symbol in file order: (plane, symbol, value, number of value bits, is DC).
    private func walk(_ emit: (Int, Int, Int, Int, Bool) -> Void) {
        @inline(__always) func size(_ v: Int) -> Int { Int.bitWidth - abs(v).leadingZeroBitCount }
        let zz = zigzag
        var pred = [0, 0, 0, 0]
        for my in 0..<mcusY { for mx in 0..<mcusX { for (c, p) in planes.enumerated() {
            for v in 0..<p.v { for h in 0..<p.h {
                let q = p.block(mx * p.h + h, my * p.v + v), d = Int(q[0]) - pred[c]
                pred[c] = Int(q[0])
                emit(c, size(d), d, size(d), true)
                var run = 0
                for k in 1..<64 {
                    let x = Int(q[zz[k]])
                    if x == 0 { run += 1; continue }
                    while run > 15 { emit(c, 0xF0, 0, 0, false); run -= 16 }
                    let n = size(x)
                    emit(c, run << 4 | n, x, n, false)
                    run = 0
                }
                if run > 0 { emit(c, 0, 0, 0, false) }
            } }
        } } }
    }

    /// Optimal code lengths, limited to 16 bits. A reserved extra symbol keeps the all-ones code unused.
    private static func huffman(_ f: [Int]) -> ([Int], [Int]) {
        var nodes: [(weight: Int, symbols: [Int])] = f.enumerated().filter { $1 > 0 }.map { ($1, [$0]) } + [(0, [256])]
        var length = [Int](repeating: 0, count: 257)
        while nodes.count > 1 {
            nodes.sort { $0.weight > $1.weight }
            let a = nodes.removeLast(), b = nodes.removeLast()
            for s in a.symbols + b.symbols { length[s] += 1 }
            nodes.append((a.weight + b.weight, a.symbols + b.symbols))
        }
        var bits = [Int](repeating: 0, count: 260)
        for l in length where l > 0 { bits[l] += 1 }
        for i in stride(from: 258, to: 16, by: -1) {
            while bits[i] > 0 {
                var j = i - 2
                while bits[j] == 0 { j -= 1 }
                bits[i] -= 2; bits[i - 1] += 1; bits[j + 1] += 2; bits[j] -= 1
            }
        }
        var last = 16
        while bits[last] == 0 { last -= 1 }
        bits[last] -= 1                                         // drop the reserved code
        let order = (0..<256).filter { length[$0] > 0 }.sorted { (length[$0], $0) < (length[$1], $1) }
        return (Array(bits[1...16]), order)
    }
}

// MARK: - Metadata

private enum Metadata {
    typealias Segment = JPEGFile.Segment
    private static let head = Array("Exif\0\0".utf8)

    /// Minimal reader for the TIFF structure inside an EXIF segment.
    private struct Exif {
        var b: [UInt8]                                          // whole segment body; TIFF data starts at 6
        let little: Bool
        init?(_ body: [UInt8]) {
            guard body.starts(with: head), body.count >= 14 else { return nil }
            b = body
            little = body[6] == 0x49
        }
        func get(_ at: Int, _ n: Int) -> Int? {
            guard at >= 0, 6 + at + n <= b.count else { return nil }
            let s = b[(6 + at)..<(6 + at + n)]
            return (little ? Array(s.reversed()) : Array(s)).reduce(0) { $0 << 8 | Int($1) }
        }
        func encode(_ v: Int, _ n: Int) -> [UInt8] {
            let s = (0..<n).map { UInt8(v >> (8 * (n - 1 - $0)) & 255) }
            return little ? s.reversed() : s
        }
        mutating func put(_ at: Int, _ n: Int, _ v: Int) { b.replaceSubrange((6 + at)..<(6 + at + n), with: encode(v, n)) }
        /// Offset of a tag's 12-byte entry.
        func entry(_ ifd: Int, _ tag: Int) -> Int? {
            guard let n = get(ifd, 2), get(ifd + 2 + 12 * n, 4) != nil else { return nil }
            return (0..<n).map { ifd + 2 + 12 * $0 }.first { get($0, 2) == tag }
        }
        func value(_ e: Int) -> Int? { get(e + 8, get(e + 2, 2) == 3 ? 2 : 4) }
        mutating func setValue(_ e: Int, _ v: Int) { put(e + 8, get(e + 2, 2) == 3 ? 2 : 4, v) }
        var ifd0: Int? { return self.get(4, 4) }
    }

    static func orientation(_ segs: [Segment]) -> Int {
        for s in segs where s.marker == 0xE1 {
            if let x = Exif(s.body), let d = x.ifd0, let e = x.entry(d, 0x0112), let v = x.value(e), (1...8).contains(v) { return v }
        }
        return 1
    }

    /// Returns false when the value could not be stored.
    static func setOrientation(_ segs: inout [Segment], _ v: Int, mayGrow: Bool) throws -> Bool {
        setXMP(&segs, v)
        guard let i = segs.firstIndex(where: { $0.marker == 0xE1 && Exif($0.body) != nil }) else {
            if v == 1 { return true }
            guard mayGrow else { return false }
            let tiff: [UInt8] = [0x4D, 0x4D, 0, 42, 0, 0, 0, 8, 0, 1, 1, 0x12, 0, 3, 0, 0, 0, 1, 0, UInt8(v), 0, 0, 0, 0, 0, 0]
            segs.insert(Segment(marker: 0xE1, body: head + tiff), at: segs.first?.marker == 0xE0 ? 1 : 0)
            return true
        }
        var x = Exif(segs[i].body)!
        guard let d = x.ifd0, let n = x.get(d, 2), x.get(d + 2 + 12 * n, 4) != nil else { return v == 1 }
        if let e = x.entry(d, 0x0112) { x.setValue(e, v) }
        else if v != 1 {
            // Append a copy of the main directory that has room for one more entry.
            guard mayGrow, x.b.count + 12 * n + 22 < 65000 else { return false }
            if x.b.count % 2 == 1 { x.b.append(0) }
            var entries = (0..<n).map { Array(x.b[(6 + d + 2 + 12 * $0)..<(6 + d + 14 + 12 * $0)]) }
            let tags = (0..<n).map { x.get(d + 2 + 12 * $0, 2)! }
            entries.insert(x.encode(0x0112, 2) + x.encode(3, 2) + x.encode(1, 4) + x.encode(v, 2) + [0, 0], at: tags.firstIndex { $0 > 0x0112 } ?? n)
            let next = Array(x.b[(6 + d + 2 + 12 * n)..<(6 + d + 6 + 12 * n)]), at = x.b.count - 6
            x.b += x.encode(n + 1, 2) + entries.flatMap { $0 } + next
            x.put(4, 4, at)
        }
        segs[i].body = x.b
        return true
    }

    /// XMP can repeat the orientation as text; it is always one digit, so it is replaced in place.
    private static func setXMP(_ segs: inout [Segment], _ v: Int) {
        for i in segs.indices where segs[i].marker == 0xE1 && Exif(segs[i].body) == nil {
            for key in ["tiff:Orientation=\"", "tiff:Orientation='", "tiff:Orientation>"] {
                let d = Data(segs[i].body)
                if let r = d.range(of: Data(key.utf8)), r.upperBound < d.count, (0x31...0x38).contains(d[r.upperBound]) {
                    segs[i].body[r.upperBound] = UInt8(0x30 + v)
                }
            }
        }
    }

    /// Updates the recorded size and erases the embedded preview, which would still show the old picture.
    static func pictureChanged(_ segs: inout [Segment], width: Int, height: Int) {
        for i in segs.indices where segs[i].marker == 0xE1 {
            guard var x = Exif(segs[i].body), let d = x.ifd0, let n = x.get(d, 2) else { continue }
            if let e = x.entry(d, 0x8769), let sub = x.value(e) {
                if let a = x.entry(sub, 0xA002) { x.setValue(a, width) }
                if let a = x.entry(sub, 0xA003) { x.setValue(a, height) }
            }
            let link = d + 2 + 12 * n
            if let t = x.get(link, 4), t != 0 {
                if let o = x.entry(t, 0x0201).flatMap(x.value), let c = x.entry(t, 0x0202).flatMap(x.value), o >= 0, c >= 0, 6 + o + c <= x.b.count {
                    for k in (6 + o)..<(6 + o + c) { x.b[k] = 0 }
                }
                x.put(link, 4, 0)
            }
            segs[i].body = x.b
        }
    }

    /// Keeps only what is needed to show the colours correctly.
    static func stripped(_ segs: [Segment]) -> [Segment] {
        segs.filter { $0.marker == 0xE0 || $0.marker == 0xEE || $0.marker == 0xE2 && $0.body.starts(with: Array("ICC_PROFILE\0".utf8)) }
    }
}
