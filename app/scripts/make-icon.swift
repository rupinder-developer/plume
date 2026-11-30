// Draws the Plume app icon (1024×1024 PNG): a black squircle with the feather ring.
//   swift scripts/make-icon.swift Resources/AppIcon-1024.png
import AppKit

let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon-1024.png"

let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size), pixelsHigh: Int(size),
                           bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                           colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
let ctx = NSGraphicsContext.current!.cgContext

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255, blue: CGFloat(hex & 0xff) / 255, alpha: a)
}

// macOS icon grid: 824pt rounded square centred in 1024, with a soft shadow.
let inset: CGFloat = 100
let body = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let squircle = CGPath(roundedRect: body, cornerWidth: 186, cornerHeight: 186, transform: nil)

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 36, color: color(0x000000, 0.45))
ctx.addPath(squircle); ctx.setFillColor(color(0x000000)); ctx.fillPath()
ctx.restoreGState()

ctx.saveGState()
ctx.addPath(squircle); ctx.clip()
let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [color(0x1c1c1e), color(0x000000)] as CFArray, locations: [0, 0.75])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: body.maxY), end: CGPoint(x: 0, y: body.minY), options: [])
ctx.restoreGState()
ctx.addPath(CGPath(roundedRect: body.insetBy(dx: 2, dy: 2), cornerWidth: 184, cornerHeight: 184, transform: nil))
ctx.setStrokeColor(color(0xffffff, 0.14)); ctx.setLineWidth(4); ctx.strokePath()

// The feather ring, on the 100×100 design grid (top-left origin), mapped into the tile.
let grid = body.insetBy(dx: 40, dy: 40)
let s = grid.width / 100
func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: grid.minX + x * s, y: grid.maxY - y * s) }
let ink = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                     colors: [color(0xffffff), color(0x9ca3af)] as CFArray, locations: [0, 1])!

let mark = CGMutablePath()
let r: CGFloat = 33 * s
mark.addEllipse(in: CGRect(x: p(50, 50).x - r, y: p(50, 50).y - r, width: r * 2, height: r * 2))
let ring = mark.copy(strokingWithWidth: 6 * s, lineCap: .round, lineJoin: .round, miterLimit: 10)
let feather = CGMutablePath()
feather.move(to: p(64, 31))
feather.addCurve(to: p(36, 67), control1: p(47, 33), control2: p(37, 47))
feather.addCurve(to: p(59, 46), control1: p(46, 63), control2: p(54, 56))
feather.addCurve(to: p(49, 47), control1: p(55, 47), control2: p(52, 47))
feather.addCurve(to: p(64, 31), control1: p(55, 44), control2: p(60, 39))
feather.closeSubpath()

ctx.saveGState()
ctx.addPath(ring); ctx.addPath(feather); ctx.clip()
ctx.drawLinearGradient(ink, start: p(17, 17), end: p(83, 83), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
ctx.restoreGState()

NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("Wrote \(out)")
