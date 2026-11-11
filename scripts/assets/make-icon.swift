// Renders the app icon: a script page on teal, tilted, with one line highlighted (yours).
// Usage: swift scripts/assets/make-icon.swift <output.iconset>
import AppKit

func rgb(_ hex: Int, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
func bar(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: CGColor, radius: CGFloat = 20) {
    c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: radius, cornerHeight: radius, transform: nil))
    c.setFillColor(color)
    c.fillPath()
}

/// The artwork, on a 1024-unit canvas with its origin at the top left.
func draw(_ c: CGContext) {
    let teal = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [rgb(0x0FA3A3), rgb(0x0B5D7A)] as CFArray, locations: nil)!
    c.drawLinearGradient(teal, start: .zero, end: CGPoint(x: 1024, y: 1024), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    c.translateBy(x: 512, y: 512); c.rotate(by: -0.10); c.translateBy(x: -512, y: -512)
    c.setShadow(offset: CGSize(width: 0, height: 24), blur: 60, color: rgb(0x000000, 0.35))
    bar(c, 232, 150, 560, 724, rgb(0xFFFBF2), radius: 44)
    c.setShadow(offset: .zero, blur: 0, color: nil)
    for (i, width) in ([300, 420, 360, 440, 380, 250] as [CGFloat]).enumerated() {
        let y = 240 + CGFloat(i) * 96
        if i == 2 { bar(c, 272, y - 22, 480, 84, rgb(0xFFD84A)) }
        bar(c, 302, y, width, 40, rgb(0x1E2A32, i == 2 ? 1 : 0.22))
    }
}

func render(_ px: Int) -> Data {
    let size = CGFloat(px)
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    // macOS icons are a rounded square with a margin around it.
    let inset = size * 0.1
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    c.addPath(CGPath(roundedRect: rect, cornerWidth: rect.width * 0.225, cornerHeight: rect.width * 0.225, transform: nil))
    c.clip()
    c.translateBy(x: inset, y: size - inset); c.scaleBy(x: rect.width / 1024, y: -rect.width / 1024)
    draw(c)
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let out = URL(fileURLWithPath: CommandLine.arguments[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try render(base).write(to: out.appendingPathComponent("icon_\(base)x\(base).png"))
    try render(base * 2).write(to: out.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
