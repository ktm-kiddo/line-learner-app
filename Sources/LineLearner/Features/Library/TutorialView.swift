import SwiftUI
import LineLearnerCore

/// How Greenroom works, a page at a time (see `Tutorial`): shown the first time the app opens,
/// and from Help → Greenroom Tutorial. The last page opens the sample scene.
struct TutorialView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    private let pages = Tutorial.pages(for: .mac)

    var body: some View {
        let current = pages[page]
        let isLast = page == pages.count - 1
        VStack(spacing: 0) {
            VStack(spacing: 16) {
                Image(systemName: current.symbol)
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(.tint)
                    .frame(height: 76)
                Text(current.title)
                    .font(.title.bold())
                Text(current.body)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 48)
            .frame(maxHeight: .infinity)
            .id(page)
            .transition(.opacity)

            HStack(spacing: 7) {
                ForEach(pages.indices, id: \.self) { i in
                    Circle().fill(i == page ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary)).frame(width: 7, height: 7)
                }
            }
            .padding(.bottom, 18)
            .accessibilityHidden(true)

            Divider()
            HStack {
                Button(isLast ? "Close" : "Skip") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if page > 0 {
                    Button("Back") { withAnimation { page -= 1 } }
                }
                Button(isLast ? (sample == nil ? "Start" : "Open “The Box”") : "Next") {
                    if isLast { openSample() } else { withAnimation { page += 1 } }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 560, height: 440)
    }

    /// The sample scene, if it's still in the library.
    private var sample: Script? {
        model.store.scripts.first { $0.sourceText == SampleScript.fountain }
    }

    private func openSample() {
        dismiss()
        if let sample { model.selectedScriptID = sample.id }
    }
}
