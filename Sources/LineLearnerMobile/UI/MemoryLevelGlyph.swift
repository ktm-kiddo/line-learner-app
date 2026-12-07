#if !os(watchOS)
import SwiftUI
import LineLearnerCore

/// A small picture of how your line looks at a memory level: lines of text, first letters
/// followed by dots, a smudge, or only dots. The rehearsal bar's line button shows it, so the
/// button says what it's set to. Drawn in the current foreground style.
struct MemoryLevelGlyph: View {
    let level: MemoryLevel
    var size: CGFloat = 20

    var body: some View {
        Rows(level: level)
            .frame(width: size, height: size)
            .blur(radius: level == .blurred ? size * 0.07 : 0)
            .accessibilityHidden(true)
    }

    /// The glyph as an image, for a menu item: menus show only images, not views, and this one
    /// matches the button the menu opens from. Tinted like a symbol.
    static func image(_ level: MemoryLevel, size: CGFloat = 20) -> Image {
        let renderer = ImageRenderer(content: MemoryLevelGlyph(level: level, size: size).foregroundStyle(.black).padding(size * 0.1))
        #if os(iOS)
        let scale = UITraitCollection.current.displayScale
        renderer.scale = scale
        guard let image = renderer.uiImage else { return Image(systemName: level.symbol) }
        return Image(uiImage: image.withRenderingMode(.alwaysTemplate))
        #else
        renderer.scale = 2
        guard let image = renderer.nsImage else { return Image(systemName: level.symbol) }
        image.isTemplate = true
        return Image(nsImage: image)
        #endif
    }

    private nonisolated struct Rows: Shape {
        let level: MemoryLevel

        func path(in rect: CGRect) -> Path {
            // Laid out on a 20-point grid: three rows, the last one short like the end of a paragraph.
            let unit = rect.width / 20
            let rows: [(y: CGFloat, width: CGFloat)] = [(5.5, 14), (10, 14), (14.5, 9)]
            var path = Path()
            func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
                let box = CGRect(x: rect.minX + x * unit, y: rect.minY + (y - height / 2) * unit, width: width * unit, height: height * unit)
                path.addRoundedRect(in: box, cornerSize: CGSize(width: height * unit / 2, height: height * unit / 2))
            }
            for row in rows {
                switch level {
                case .full: bar(3, row.y, row.width, 2.2)
                case .blurred: bar(3, row.y, row.width, 3.2)
                case .firstLetters:
                    bar(3, row.y, 3.2, 2.2)
                    for x in stride(from: CGFloat(8.4), through: 3 + row.width, by: 3.5) { bar(x, row.y, 2.2, 2.2) }
                case .hidden:
                    for x in stride(from: CGFloat(3), through: 1.4 + row.width, by: 3.1) { bar(x, row.y, 1.7, 1.7) }
                }
            }
            return path
        }
    }
}
#endif
