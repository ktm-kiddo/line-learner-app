// Renders the iPhone app icon: the Mac icon's violet→magenta gradient and white theatre masks,
// full-bleed and opaque, as iOS wants (it rounds the corners itself).
// Usage: swift scripts/assets/make-ios-icon.swift <output.png>
import AppKit

let px = 1024
let size = CGFloat(px)
// Opaque (no alpha channel): drawn through a CGContext, since AppKit can't draw into an opaque bitmap rep.
let cg = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                   bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
NSGradient(colors: [NSColor(red: 0.55, green: 0.27, blue: 0.93, alpha: 1), NSColor(red: 0.89, green: 0.20, blue: 0.52, alpha: 1)])!
    .draw(in: NSRect(x: 0, y: 0, width: size, height: size), angle: -55)
let config = NSImage.SymbolConfiguration(pointSize: size * 0.44, weight: .semibold).applying(.init(paletteColors: [.white]))
if let symbol = NSImage(systemSymbolName: "theatermasks.fill", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
    let s = symbol.size
    symbol.draw(in: NSRect(x: (size - s.width) / 2, y: (size - s.height) / 2 - size * 0.01, width: s.width, height: s.height))
}
NSGraphicsContext.restoreGraphicsState()
try NSBitmapImageRep(cgImage: cg.makeImage()!).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
