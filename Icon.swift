// Draws the app icon: a chiffon cake seen from above, with a camera lens in its centre. Usage: icon <out.png>
import AppKit
let c = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let mid = CGPoint(x: 512, y: 512)
func rgb(_ h: Int, _ a: Double = 1) -> CGColor {
    CGColor(srgbRed: Double(h >> 16) / 255, green: Double(h >> 8 & 255) / 255, blue: Double(h & 255) / 255, alpha: a)
}
func disc(_ r: Double, _ color: CGColor, _ p: CGPoint = mid) {
    c.setFillColor(color); c.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
}
/// Round cake outline with soft ridges, like the ones a fluted tin leaves.
func fluted(_ r: Double, _ depth: Double) -> CGPath {
    let p = CGMutablePath()
    for i in 0..<720 {
        let a = Double(i) * .pi / 360, k = r + depth * cos(a * 14)
        let q = CGPoint(x: 512 + k * cos(a), y: 512 + k * sin(a))
        if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
    }
    p.closeSubpath()
    return p
}
c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil))
c.setFillColor(rgb(0xF7A9B8)); c.fillPath()

c.saveGState()
c.setShadow(offset: CGSize(width: 0, height: -14), blur: 30, color: rgb(0x7A2E45, 0.45))
c.addPath(fluted(318, 11)); c.setFillColor(rgb(0xD9903D)); c.fillPath()
c.restoreGState()
c.addPath(fluted(286, 9)); c.setFillColor(rgb(0xF6CB72)); c.fillPath()
c.addPath(fluted(232, 5)); c.setFillColor(rgb(0xFFE3A3)); c.fillPath()

disc(150, rgb(0xD9903D))
disc(128, rgb(0x2B2140))
disc(98, rgb(0x4A3B78))
disc(62, rgb(0x7C6BC4))
disc(30, rgb(0x2B2140))
disc(24, rgb(0xFFFFFF, 0.9), CGPoint(x: 466, y: 562))
disc(11, rgb(0xFFFFFF, 0.6), CGPoint(x: 560, y: 470))
try! NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
