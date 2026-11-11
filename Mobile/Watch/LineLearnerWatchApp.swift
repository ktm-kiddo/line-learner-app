import SwiftUI
import LineLearnerWatch

/// The Apple Watch app. Everything it does lives in the LineLearnerWatch package target, which
/// also builds (and is tested) on the Mac; this is just the shell watchOS launches.
@main
struct LineLearnerWatchApp: App {
    init() {
        LineLearnerWatchRootView.prepare()
    }

    var body: some Scene {
        WindowGroup {
            LineLearnerWatchRootView()
        }
    }
}
