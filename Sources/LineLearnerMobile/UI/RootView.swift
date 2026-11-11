#if !os(watchOS)
// The iPhone app only: the watch app (LineLearnerWatch) shares this module's engine, not its screens.
import SwiftUI
import LineLearnerCore

/// The whole app, for the iOS app target to show: the library, and a script once opened.
/// Files opened from AirDrop, Files or Mail arrive through `onOpenURL` and are imported.
public struct LineLearnerRootView: View {
    @State private var model = PhoneModel.shared
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    /// Call as the app launches, before any screen exists: starts listening for the Apple Watch,
    /// which can launch the app in the background to fetch scripts or control a rehearsal.
    public static func prepare() {
        _ = PhoneModel.shared
    }

    public var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            LibraryView()
                .navigationDestination(for: UUID.self) { ScriptView(scriptID: $0) }
        }
        .environment(model)
        .themed(model.theme)
        #if os(iOS)
        .onChange(of: model.theme, initial: true) { _, theme in theme.applyToWindows() }
        #endif
        .onOpenURL { model.open($0) }
        .overlay {
            if let importing = model.importing { ImportingOverlay(importing: importing) }
        }
        .animation(.easeOut(duration: 0.2), value: model.importing)
        // Outside `.environment(model)` above, so each sheet is handed the model itself.
        .sheet(item: $model.adding) { request in
            AddScriptView(initialURL: request.url).environment(model).themed(model.theme)
        }
        .sheet(isPresented: $model.showTutorial) {
            TutorialView().environment(model).themed(model.theme)
        }
        .task { model.welcomeIfFresh() }
        // Back on screen: Greenroom Supporter may have been bought on the watch (or refunded) meanwhile.
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await model.supporter.refresh() } }
        }
        .alert(model.notice?.title ?? "", isPresented: Binding(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } }),
               presenting: model.notice) { _ in
            Button("OK") {}
        } message: { notice in
            Text(notice.message)
        }
    }
}

private struct ImportingOverlay: View {
    let importing: PhoneModel.Importing

    var body: some View {
        ZStack {
            Rectangle().fill(.black.opacity(0.25)).ignoresSafeArea()
            VStack(spacing: 14) {
                Text("Adding “\(importing.name)”")
                    .font(.headline)
                    .multilineTextAlignment(.center)
                ProgressView(value: importing.progress)
                    .frame(width: 220)
                Text("Unpacking the voices…")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(24)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(32)
        }
        .transition(.opacity)
    }
}
#endif
