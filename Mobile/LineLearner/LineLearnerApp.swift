import SwiftUI
import LineLearnerMobile

/// The iPhone app. Everything it does lives in the LineLearnerMobile package target, which
/// also builds (and is tested) on the Mac; this is just the shell iOS launches.
@main
struct LineLearnerApp: App {
    init() {
        LineLearnerRootView.prepare()
    }

    var body: some Scene {
        WindowGroup {
            LineLearnerRootView()
        }
    }
}
