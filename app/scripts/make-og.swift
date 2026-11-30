// Draws the website's social preview (1200×630): icon, tagline and the panel screenshot.
//   swift scripts/make-og.swift <icon.png> <panel.png> <out.png>
import AppKit
let args = CommandLine.arguments
let icon = NSImage(contentsOfFile: args[1])!, panel = NSImage(contentsOfFile: args[2])!
let W: CGFloat = 1200, H: CGFloat = 630
let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(W), pixelsHigh: Int(H), bitsPerSample: 8, samplesPerPixel: 4,
                           hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
NSColor.black.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
NSGradient(colors: [NSColor(white: 1, alpha: 0.10), NSColor(white: 1, alpha: 0)])!
    .draw(fromCenter: NSPoint(x: 330, y: 630), radius: 0, toCenter: NSPoint(x: 330, y: 630), radius: 520, options: [])
icon.draw(in: NSRect(x: 70, y: 400, width: 140, height: 140))
func text(_ s: String, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor, _ p: NSPoint) {
    (s as NSString).draw(at: p, withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .kern: -size * 0.02])
}
text("Plume", 64, .bold, .white, NSPoint(x: 86, y: 300))
text("Select. Press ⌥⌘R.", 34, .semibold, .white, NSPoint(x: 88, y: 240))
text("Send something better.", 34, .semibold, NSColor(white: 0.6, alpha: 1), NSPoint(x: 88, y: 196))
text("Free & open source for macOS · Bring your own AI", 20, .regular, NSColor(white: 0.5, alpha: 1), NSPoint(x: 88, y: 120))
let pw: CGFloat = 520, ph = pw * panel.size.height / panel.size.width
panel.draw(in: NSRect(x: 620, y: (H - ph) / 2, width: pw, height: ph))
NSGraphicsContext.restoreGraphicsState()
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: args[3]))
