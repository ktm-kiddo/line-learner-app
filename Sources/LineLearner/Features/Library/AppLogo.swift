import SwiftUI

/// Greenroom's icon, drawn: a script page on teal, tilted, with one line highlighted (yours).
/// The same artwork as `scripts/assets/make-icon.swift`, so the welcome screen shows the app's
/// real icon even when run outside its bundle.
struct AppLogo: View {
    var size: CGFloat = 96

    var body: some View {
        Canvas { c, canvas in
            let k = canvas.width / 1024
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: x * k, y: y * k, width: w * k, height: h * k)
            }
            let tile = Path(roundedRect: CGRect(origin: .zero, size: canvas), cornerRadius: canvas.width * 0.225, style: .continuous)
            c.fill(tile, with: .linearGradient(Gradient(colors: [Self.color(0x0FA3A3), Self.color(0x0B5D7A)]),
                                               startPoint: .zero, endPoint: CGPoint(x: canvas.width, y: canvas.height)))
            c.clip(to: tile)
            c.translateBy(x: canvas.width / 2, y: canvas.height / 2)
            c.rotate(by: .radians(-0.10))
            c.translateBy(x: -canvas.width / 2, y: -canvas.height / 2)
            var page = c
            page.addFilter(.shadow(color: .black.opacity(0.35), radius: 30 * k, y: 24 * k))
            page.fill(Path(roundedRect: rect(232, 150, 560, 724), cornerRadius: 44 * k), with: .color(Self.color(0xFFFBF2)))
            let ink = Self.color(0x1E2A32)
            for (i, width) in ([300, 420, 360, 440, 380, 250] as [CGFloat]).enumerated() {
                let y = 240 + CGFloat(i) * 96
                if i == 2 { c.fill(Path(roundedRect: rect(272, y - 22, 480, 84), cornerRadius: 20 * k), with: .color(Self.color(0xFFD84A))) }
                c.fill(Path(roundedRect: rect(302, y, width, 40), cornerRadius: 20 * k), with: .color(ink.opacity(i == 2 ? 1 : 0.22)))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private static func color(_ hex: Int) -> Color {
        Color(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}
