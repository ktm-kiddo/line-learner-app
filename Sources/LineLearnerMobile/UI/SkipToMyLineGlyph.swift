#if !os(watchOS)
import SwiftUI

/// A small picture of what "skip to my next line" does: past the lines in between (faint), an
/// arrow lands on the line right above yours (the heavy one at the bottom), so you hear your
/// cue. Not the usual ⏭, which says "next" and nothing about where you end up. Drawn in the
/// current foreground style.
struct SkipToMyLineGlyph: View {
    var size: CGFloat = 22

    var body: some View {
        ZStack {
            Bars(skipped: true).opacity(0.35)
            Bars(skipped: false)
            Arrow().stroke(style: StrokeStyle(lineWidth: size * 0.09, lineCap: .round, lineJoin: .round))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// On a 20-point grid: two lines skipped over, the cue line the arrow points at, your line.
    private nonisolated struct Bars: Shape {
        let skipped: Bool

        func path(in rect: CGRect) -> Path {
            let unit = rect.width / 20
            var path = Path()
            func bar(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
                let box = CGRect(x: rect.minX + x * unit, y: rect.minY + (y - height / 2) * unit, width: width * unit, height: height * unit)
                path.addRoundedRect(in: box, cornerSize: CGSize(width: height * unit / 2, height: height * unit / 2))
            }
            if skipped {
                bar(8, 2.6, 10, 1.8)
                bar(8, 6.3, 7, 1.8)
            } else {
                bar(12.5, 10.4, 5.5, 1.8)  // the line before yours: where you land
                bar(2, 15.9, 16, 3.4)      // yours
            }
            return path
        }
    }

    /// Down the margin past the skipped lines, then across to the line before yours.
    private nonisolated struct Arrow: Shape {
        func path(in rect: CGRect) -> Path {
            let unit = rect.width / 20
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * unit, y: rect.minY + y * unit) }
            var path = Path()
            path.move(to: point(3.6, 2.2))
            path.addLine(to: point(3.6, 8))
            path.addQuadCurve(to: point(6, 10.4), control: point(3.6, 10.4))
            path.addLine(to: point(10, 10.4))
            path.move(to: point(7.9, 8.2))
            path.addLine(to: point(10.1, 10.4))
            path.addLine(to: point(7.9, 12.6))
            return path
        }
    }
}
#endif
