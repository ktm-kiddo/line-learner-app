#if !os(watchOS)
import SwiftUI
import LineLearnerCore

/// How Greenroom works, a page at a time (see `Tutorial`). The last page opens the sample scene.
struct TutorialView: View {
    @Environment(PhoneModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    private let pages = Tutorial.pages(for: Screen.hasAppleWatch ? .iPhone : .iPad)

    var body: some View {
        let isLast = page == pages.count - 1
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(isLast ? "Done" : "Skip") { dismiss() }
                    .padding(16)
            }
            TabView(selection: $page) {
                ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                    PageView(page: page).tag(index)
                }
            }
            #if os(iOS)
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            #endif
            Button {
                if isLast { openSample() } else { withAnimation { page += 1 } }
            } label: {
                Text(isLast ? (sample == nil ? "Start" : "Open “The Box”") : "Next")
                    .fontWeight(.semibold)
                    .frame(maxWidth: 360)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.borderedProminent)
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
        }
        .pageBackground(model.theme)
    }

    /// The sample scene, if it's still in the library.
    private var sample: Script? {
        model.library.scripts.first { $0.sourceText == SampleScript.fountain }
    }

    private func openSample() {
        dismiss()
        if let sample { model.path = [sample.id] }
    }
}

private struct PageView: View {
    let page: Tutorial.Page

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: page.symbol)
                    .font(.system(size: 64, weight: .light))
                    .foregroundStyle(.tint)
                    .frame(height: 90)
                    .padding(.top, 40)
                Text(page.title)
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                Text(page.body)
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 440)
            .padding(.horizontal, 32)
            .padding(.bottom, 48)
            .frame(maxWidth: .infinity)
        }
    }
}
#endif
