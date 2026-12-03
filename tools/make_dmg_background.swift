// Background for the installer window (660×400 pt): a hint line and an arrow from the app icon
// (left, x≈170) to the Applications folder (right, x≈490). Writes 1× and 2× PNGs.
// usage: swift make_dmg_background.swift OUT_DIR
import AppKit

let outDir = CommandLine.arguments[1]
let W: CGFloat = 660, H: CGFloat = 400
let violet = NSColor(srgbRed: 0.47, green: 0.32, blue: 0.88, alpha: 1)

func render(scale: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W * scale), pixelsHigh: Int(H * scale),
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    // soft neutral background
    NSGradient(starting: NSColor(white: 0.985, alpha: 1), ending: NSColor(white: 0.94, alpha: 1))!
        .draw(in: NSRect(x: 0, y: 0, width: W, height: H), angle: -90)
    // hint (Finder draws icons at y≈190 from the top → 210 from the bottom)
    let para = NSMutableParagraphStyle(); para.alignment = .center
    let title = NSAttributedString(string: "将 Rem 拖到「应用程序」即可安装", attributes: [
        .font: NSFont.systemFont(ofSize: 17, weight: .semibold), .foregroundColor: NSColor(white: 0.2, alpha: 1), .paragraphStyle: para])
    title.draw(in: NSRect(x: 0, y: H - 70, width: W, height: 26))
    let sub = NSAttributedString(string: "首次打开：系统设置 → 隐私与安全性 → 仍要打开", attributes: [
        .font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor(white: 0.45, alpha: 1), .paragraphStyle: para])
    sub.draw(in: NSRect(x: 0, y: 46, width: W, height: 18))
    // arrow between the two icons
    let y = H - 190
    let path = NSBezierPath()
    path.move(to: NSPoint(x: 262, y: y)); path.line(to: NSPoint(x: 392, y: y))
    path.move(to: NSPoint(x: 378, y: y + 12)); path.line(to: NSPoint(x: 396, y: y)); path.line(to: NSPoint(x: 378, y: y - 12))
    path.lineWidth = 4; path.lineCapStyle = .round; path.lineJoinStyle = .round
    violet.withAlphaComponent(0.75).setStroke()
    path.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

for (scale, name) in [(1.0, "bg.png"), (2.0, "bg@2x.png")] {
    try! render(scale: CGFloat(scale)).representation(using: .png, properties: [:])!
        .write(to: URL(fileURLWithPath: "\(outDir)/\(name)"))
}
print("wrote \(outDir)/bg.png and bg@2x.png")
