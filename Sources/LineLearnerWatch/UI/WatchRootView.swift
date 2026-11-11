import SwiftUI
import LineLearnerCore

/// The watch app's whole interface; the Xcode shell (Mobile/Watch) shows this and nothing else.
public struct LineLearnerWatchRootView: View {
    @State private var model = WatchModel.shared

    public init() {}

    /// Connects to the iPhone. Called as the app launches, which may be in the background, to
    /// take in a script the phone has sent.
    public static func prepare() { _ = WatchModel.shared }

    public var body: some View {
        if model.isUnlocked {
            app
        } else {
            LockedScreen()
                .environment(model)
        }
    }

    private var app: some View {
        NavigationStack(path: $model.path) {
            LibraryScreen()
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .script(let id): ScriptScreen(scriptID: id)
                    case .scenes(let id): ScenesScreen(scriptID: id)
                    case .scene(let id, let blocks, let title): SceneScreen(scriptID: id, blocks: blocks, title: title)
                    case .part(let id): PartScreen(scriptID: id)
                    case .runLines(let id, let blocks): RunLinesScreen(scriptID: id, blocks: blocks)
                    case .player: PlayerScreen()
                    case .remote: RemoteScreen()
                    }
                }
        }
        .environment(model)
        .tint(Theme.accent)
        #if targetEnvironment(simulator)
        .task { await model.openForTesting() }
        #endif
    }
}
