import Foundation
import Testing
@testable import LineLearnerCore

@Suite("Themes")
struct ThemeTests {
    @Test("Every theme is saved and read back as itself")
    func roundTrip() {
        for theme in AppTheme.allCases {
            #expect(AppTheme(saved: theme.rawValue) == theme)
        }
    }

    @Test("Retired themes become the nearest one left, and keep looking dark")
    func retired() {
        #expect(AppTheme(saved: "ghostLight") == .promptBook)
        #expect(AppTheme(saved: "curtainUp") == .playbill)
        #expect(AppTheme.formerAppearance(saved: "ghostLight") == .dark)
        #expect(AppTheme.formerAppearance(saved: "curtainUp") == .dark)
        #expect(AppTheme.formerAppearance(saved: "promptBook") == .light)
        #expect(AppTheme(saved: "neon") == nil)
    }

    @Test("Every theme but the system's has its own colours in light and dark")
    func palettes() {
        for theme in AppTheme.allCases where theme != .standard {
            for dark in [false, true] {
                let palette = theme.palette(dark: dark)
                #expect(palette.page != nil && palette.card != nil && palette.tint != nil)
                #expect(palette.page != palette.card)
            }
        }
    }
}
