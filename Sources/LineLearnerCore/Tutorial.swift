import Foundation

/// How Greenroom works, a page at a time: shown the first time the app opens (along with the
/// sample scene), and again from Settings on iPhone or the Help menu on the Mac.
public enum Tutorial {
    public enum Device: Sendable { case mac, iPhone, iPad }

    public struct Page: Identifiable, Sendable {
        public let symbol: String
        public let title: String
        public let body: String
        public var id: String { title }
    }

    public static func pages(for device: Device) -> [Page] {
        let mac = device == .mac
        let elsewhere: Page = switch device {
        case .mac:
            Page(symbol: "iphone.and.arrow.forward",
                 title: "Take It With You",
                 body: "Choose Send Script in the Export menu and AirDrop it to your iPhone: Greenroom there reads it with the same voices, and it comes to your Apple Watch too.")
        case .iPhone:
            Page(symbol: "applewatch",
                 title: "On Your Wrist and Your Mac",
                 body: "Rehearse on your Apple Watch, phone or no phone. Greenroom on a Mac has the same voices, and can send its scripts here.")
        case .iPad:
            // An iPad can't pair with an Apple Watch.
            Page(symbol: "laptopcomputer.and.arrow.down",
                 title: "On Your Mac Too",
                 body: "Greenroom on a Mac has the same voices. Choose Send Script there and AirDrop it here to carry on where you left off.")
        }
        return [
            Page(symbol: "theatermasks",
                 title: "Welcome to Greenroom",
                 body: "Learn your lines by rehearsing with a cast that never gets tired. It reads everyone else's lines, waits for yours, and helps when you're stuck."),
            Page(symbol: "doc.badge.plus",
                 title: "Add Your Script",
                 body: mac
                    ? "Click New Script, then drop in a PDF (even a scan), Word, Final Draft, Fountain or text file, or a photo of the pages, or paste the text. Greenroom works out who says what."
                    : "Tap + to add a script: open a PDF or other file, scan the paper pages with the camera, or paste the text. Greenroom works out who says what."),
            Page(symbol: "person.crop.circle.badge.checkmark",
                 title: "Choose Your Part",
                 body: mac
                    ? "In the Cast panel, click the masks next to the character you're playing. Each of the others gets a voice of their own, which you can change."
                    : "Tap the person button at the top of a script and choose who you're playing. Everyone else gets a voice to suit them: tap a character there to hear others."),
            Page(symbol: "headphones",
                 title: "Listen",
                 body: mac
                    ? "Press play to hear the scene read aloud, your lines included, to get it in your ear. Your keyboard's play and skip keys work too."
                    : "Press play to hear the scene read aloud, your lines included, to get it in your ear. It keeps playing with the screen locked, so you can listen on the go."),
            Page(symbol: "mic",
                 title: "Perform",
                 body: "Switch to Perform and the cast waits for you to say your lines, listening as you speak and showing how close you were. Stuck? Just say “Line!”"),
            Page(symbol: "eye.slash",
                 title: "Hide Your Lines",
                 body: mac
                    ? "As you learn a part, hide more of it: full text, then first letters, then nothing at all. The button right of play on the rehearsal bar sets how much shows, and pictures the setting it’s on."
                    : "As you learn a part, hide more of it: full text, then first letters, then nothing at all. The button right of play sets how much shows, and pictures the setting it’s on."),
            elsewhere,
            Page(symbol: "play.circle",
                 title: "Try It Now",
                 body: "“The Box” is a short scene to practise on. Open it, choose the Kid or the Parent, and press play."),
        ]
    }
}
