// Build Rem's macOS app icon from the artwork: crop the rounded-square body out of its backdrop,
// re-mask it with the macOS icon shape and place it on the standard 1024 grid (824 body + shadow).
// usage: swift make_icon.swift SOURCE.jpg OUT-1024.png X0 Y0 SIZE   (body bbox in source pixels, top-left origin)
import AppKit

let a = CommandLine.arguments
let src = NSImage(contentsOfFile: a[1])!
let (x0, y0, size) = (CGFloat(Double(a[3])!), CGFloat(Double(a[4])!), CGFloat(Double(a[5])!))
guard let cg = src.cgImage(forProposedRect: nil, context: nil, hints: nil) else { fatalError("bad image") }
let inset: CGFloat = 3                                   // skip anti-aliased backdrop at the edge
let crop = cg.cropping(to: CGRect(x: x0 + inset, y: y0 + inset, width: size - 2 * inset, height: size - 2 * inset))!

let canvas = 1024, body: CGFloat = 824, origin: CGFloat = 100
let ctx = CGContext(data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
let rect = CGRect(x: origin, y: origin + 6, width: body, height: body)     // a hair above center, room for shadow
let radius = body * 0.2275
let path = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

// soft drop shadow (macOS icon style)
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: NSColor.black.withAlphaComponent(0.32).cgColor)
ctx.addPath(path)
ctx.setFillColor(NSColor(srgbRed: 0.10, green: 0.15, blue: 0.35, alpha: 1).cgColor)
ctx.fillPath()
ctx.restoreGState()

// artwork clipped to the icon shape
ctx.saveGState()
ctx.addPath(path)
ctx.clip()
ctx.interpolationQuality = .high
ctx.draw(crop, in: rect)
ctx.restoreGState()

let out = NSBitmapImageRep(cgImage: ctx.makeImage()!)
try! out.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: a[2]))
print("wrote \(a[2])")
