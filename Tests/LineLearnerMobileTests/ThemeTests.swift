import Foundation
import SwiftUI
import Testing
import AppKit
@testable import LineLearnerMobile

/// SwiftUI resolves colours on its async render thread while something animates (the phone
/// crashed there a line or two into a scene), so the character colours must resolve off the main actor.
@Suite("Theme")
struct ThemeTests {
    @Test func charactersColoursResolveOffTheMainThread() async {
        let colours = await MainActor.run { Theme.characterColors + [Theme.go] }
        let resolved = await withCheckedContinuation { continuation in
            DispatchQueue.global().async {
                #expect(!Thread.isMainThread)
                continuation.resume(returning: colours.compactMap { colour in
                    var rgb: NSColor?
                    NSAppearance(named: .aqua)!.performAsCurrentDrawingAppearance {
                        rgb = NSColor(colour).usingColorSpace(.sRGB)
                    }
                    return rgb
                })
            }
        }
        #expect(resolved.count == colours.count)
    }
}
