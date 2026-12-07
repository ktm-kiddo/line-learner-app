#if !os(watchOS)
import SwiftUI

/// Greenroom's privacy policy, from Settings. The same as PRIVACY.md at the top of the repository
/// (the one App Store Connect links to): keep the two in step.
struct PrivacyView: View {
    @Environment(PhoneModel.self) private var model
    private static let sections: [(title: String, body: String)] = [
        ("Nothing is collected",
         "Greenroom has no accounts, no analytics and no ads, and doesn't track you. Nothing you add to it is sent to us or anyone else."),
        ("Your scripts",
         "Scripts, and any audio that comes with them, are kept on this \(Screen.deviceName). Files, scanned pages and photos are read on the \(Screen.deviceName) itself."),
        ("The microphone",
         "In Perform, Greenroom listens while you say your lines, to know when you've finished. Your speech is turned into text on the \(Screen.deviceName); it isn't recorded or sent anywhere."),
        ("The camera",
         "Used only when you choose to scan the pages of a script. The pages are read on the \(Screen.deviceName) and not kept as photos."),
        ("Voices",
         "The voices run on this \(Screen.deviceName): nothing you rehearse is sent anywhere to be read aloud. They're downloaded once, when you ask, from the sherpa-onnx project on GitHub, which sees the request as any website would."),
        ("Apple Watch",
         "Your iPhone sends your scripts and their audio straight to your own Apple Watch, and the watch sends back the controls you press."),
    ]

    var body: some View {
        Form {
            Group {
                ForEach(Self.sections, id: \.title) { section in
                    Section(section.title) {
                        Text(section.body)
                    }
                }
            }
            .listRowBackground(model.theme.card)
        }
        .themedList(model.theme)
        .navigationTitle("Privacy")
        .inlineTitle()
    }
}
#endif
