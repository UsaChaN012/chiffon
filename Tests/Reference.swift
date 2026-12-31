import AppKit

/// Straightforward float decoder used only to check the lossless code: one sample plane per colour channel.
enum Reference {
    struct Plane { var w: Int, h: Int, s: [Double] }

    static func planes(_ c: Coefficients) -> [Plane] {
        var basis = [Double](repeating: 0, count: 64)
        for x in 0..<8 { for k in 0..<8 {
            let angle: Double = Double((2 * x + 1) * k) * Double.pi / 16
            basis[x * 8 + k] = (k == 0 ? 0.125.squareRoot() : 0.5) * cos(angle)
        } }
        return c.planes.map { p in
            let W = p.w * 8, H = p.hBlocks * 8
            var out = [Double](repeating: 0, count: W * H)
            for by in 0..<p.hBlocks { for bx in 0..<p.w {
                let q = p.block(bx, by)
                for k in 0..<64 where q[k] != 0 {
                    let amp = Double(q[k]) * Double(p.quant[k]), v = k / 8, u = k % 8
                    for y in 0..<8 { for x in 0..<8 {
                        out[(by * 8 + y) * W + bx * 8 + x] += amp * basis[y * 8 + v] * basis[x * 8 + u]
                    } }
                }
            } }
            return Plane(w: W, h: H, s: out)
        }
    }
    /// Largest difference between any sample of `a` and its counterpart in the turned picture `b`.
    static func worst(_ a: [Plane], _ b: [Plane], _ t: Turn) -> Double {
        var worst = 0.0
        for (p, q) in zip(a, b) {
            guard q.w == (t.transpose ? p.h : p.w), q.h == (t.transpose ? p.w : p.h) else { return 999 }
            for y in 0..<p.h { for x in 0..<p.w {
                var X = t.transpose ? y : x, Y = t.transpose ? x : y
                if t.flipH { X = q.w - 1 - X }
                if t.flipV { Y = q.h - 1 - Y }
                worst = max(worst, abs(p.s[y * p.w + x] - q.s[Y * q.w + X]))
            } }
        }
        return worst
    }
    static func bytes(_ i: CGImage) -> [Double] {
        let c = try! Ops.context(i.width, i.height)
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        let p = c.data!.assumingMemoryBound(to: UInt8.self)
        var out: [Double] = []
        out.reserveCapacity(i.width * i.height * 3)
        for y in 0..<i.height { for x in 0..<i.width { for k in 0..<3 { out.append(Double(p[y * c.bytesPerRow + x * 4 + k])) } } }
        return out
    }
    /// Mean brightness difference; not affected by how colour is upsampled.
    static func luma(_ a: CGImage, _ b: CGImage) -> Double {
        guard a.width == b.width, a.height == b.height else { return 999 }
        let p = bytes(a), q = bytes(b)
        var sum = 0.0
        for i in stride(from: 0, to: p.count, by: 3) {
            let r = p[i] - q[i], g = p[i + 1] - q[i + 1], bl = p[i + 2] - q[i + 2]
            sum += abs(0.299 * r + 0.587 * g + 0.114 * bl)
        }
        return sum / Double(p.count / 3)
    }
}
