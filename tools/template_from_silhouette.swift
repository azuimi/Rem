// Menu-bar template icon from a dark-on-light silhouette image (Rem's cat in its nightcap).
// alpha = how dark a pixel is between the background and the ink; cropped to the ink, centered in a
// square, box-filtered to 18 px (1×) and 36 px (2×). Writes a magnified preview too.
// usage: swift template_from_silhouette.swift SILHOUETTE.jpg OUT_DIR PREVIEW.png
import AppKit

let a = CommandLine.arguments
let src = NSBitmapImageRep(data: NSImage(contentsOfFile: a[1])!.tiffRepresentation!)!
let W = src.pixelsWide, H = src.pixelsHigh

func lum(_ x: Int, _ y: Int) -> Double {
    guard let c = src.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return 1 }
    return 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
}
let bg = (lum(8, 8) + lum(W - 9, 8) + lum(8, H - 9) + lum(W - 9, H - 9)) / 4
var ink = 1.0
var alpha = [Double](repeating: 0, count: W * H)
for y in 0..<H { for x in 0..<W { ink = min(ink, lum(x, y)) } }
var minX = W, maxX = 0, minY = H, maxY = 0
for y in 0..<H { for x in 0..<W {
    let v = max(0, min(1, (bg - lum(x, y)) / (bg - ink) * 1.08 - 0.04))     // clean up JPEG noise at both ends
    alpha[y * W + x] = v
    if v > 0.5 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
} }
print(String(format: "background %.2f ink %.2f, bbox x %d…%d y %d…%d", bg, ink, minX, maxX, minY, maxY))

/// Binary ink mask with gaps thinner than ~2r source pixels filled (morphological closing).
/// At 18 px the cap's white stripes and stars are far below one pixel: left in, they average into a
/// translucent gray. Filled, the glyph is solid white in the menu bar like the system icons.
func closedMask(_ r: Int) -> [Double] {
    var m = alpha.map { $0 > 0.5 ? 1 : 0 } as [Int]
    guard r > 0 else { return m.map(Double.init) }
    func pass(_ src: [Int], horizontal: Bool, dilate: Bool) -> [Int] {
        var out = [Int](repeating: 0, count: W * H)
        let lines = horizontal ? H : W, len = horizontal ? W : H
        var prefix = [Int](repeating: 0, count: len + 1)
        for l in 0..<lines {
            for k in 0..<len { prefix[k + 1] = prefix[k] + src[horizontal ? l * W + k : k * W + l] }
            for k in 0..<len {
                let lo = max(0, k - r), hi = min(len - 1, k + r)
                let ones = prefix[hi + 1] - prefix[lo]
                let v = dilate ? (ones > 0 ? 1 : 0) : (ones == hi - lo + 1 ? 1 : 0)
                out[horizontal ? l * W + k : k * W + l] = v
            }
        }
        return out
    }
    m = pass(pass(m, horizontal: true, dilate: true), horizontal: false, dilate: true)
    m = pass(pass(m, horizontal: true, dilate: false), horizontal: false, dilate: false)
    return m.map(Double.init)
}

func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
    let t = max(0, min(1, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)
}

func render(_ n: Int, close r: Int = 0, margin: Double = 0.02) -> NSBitmapImageRep {
    let ink = r > 0 ? closedMask(r) : alpha
    let side = Double(max(maxX - minX, maxY - minY) + 1) * (1 + 2 * margin)
    let cx = Double(minX + maxX) / 2, cy = Double(minY + maxY) / 2
    let ox = cx - side / 2, oy = cy - side / 2, step = side / Double(n)
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    for j in 0..<n { for i in 0..<n {
        let x0 = Int(ox + Double(i) * step), x1 = Int(ox + Double(i + 1) * step)
        let y0 = Int(oy + Double(j) * step), y1 = Int(oy + Double(j + 1) * step)
        var sum = 0.0, count = 0.0
        for y in y0..<max(y0 + 1, y1) { for x in x0..<max(x0 + 1, x1) {
            count += 1
            if x >= 0, x < W, y >= 0, y < H { sum += ink[y * W + x] }
        } }
        let a = r > 0 ? smoothstep(0.12, 0.72, sum / count) : sum / count   // solid inside, crisp edges
        rep.setColor(NSColor(deviceRed: 0, green: 0, blue: 0, alpha: a), atX: i, y: j)
    } }
    return rep
}

for (n, r, name) in [(18, 7, "StatusIcon.png"), (36, 4, "StatusIcon@2x.png")] {
    try! render(n, close: r).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(a[2])/\(name)"))
}

let big = render(256), one = render(18, close: 7), two = render(36, close: 4)
let sheet = NSImage(size: NSSize(width: 560, height: 280), flipped: false) { _ in
    NSColor.white.setFill(); NSRect(x: 0, y: 0, width: 560, height: 280).fill()
    NSGraphicsContext.current?.imageInterpolation = .none
    big.draw(in: NSRect(x: 12, y: 12, width: 256, height: 256))
    for (k, bgc) in [NSColor(white: 0.92, alpha: 1), NSColor(white: 0.12, alpha: 1)].enumerated() {
        let y = CGFloat(150 - k * 130)
        bgc.setFill(); NSRect(x: 290, y: y, width: 260, height: 110).fill()
        for (m, rep) in [one, two].enumerated() {
            let r = NSRect(x: 305 + m * 120, y: Int(y) + 15, width: 80, height: 80)
            let img = NSImage(size: r.size); img.addRepresentation(rep)
            let tinted = NSImage(size: r.size, flipped: false) { rr in
                img.draw(in: rr); (k == 1 ? NSColor.white : NSColor.black).set(); rr.fill(using: .sourceIn); return true }
            tinted.draw(in: r)
        }
    }
    return true
}
try! NSBitmapImageRep(data: sheet.tiffRepresentation!)!.representation(using: .png, properties: [:])!
    .write(to: URL(fileURLWithPath: a[3]))
print("wrote \(a[2])/StatusIcon.png, @2x and \(a[3])")
