import AVFoundation
import Foundation

/// On iOS and watchOS, playback and the microphone share one audio session, which has to be set
/// up for both before either starts. (macOS has no session; there these do nothing.)
///
/// - `playAndRecord`, so the cast's lines and listening for yours can follow each other directly.
/// - `defaultToSpeaker`: otherwise iOS plays a recording session through the earpiece, as if on a call.
/// - `allowBluetoothA2DP` (not hands-free Bluetooth): AirPods keep full-quality sound, and your
///   lines are heard through the phone's microphone, rather than the whole session dropping to
///   phone-call quality whenever the microphone opens.
enum AudioSession {
    /// The session is ours: a rehearsal has played since the app last gave the speaker back.
    private(set) static var isActive = false

    /// The rehearsal will listen for your lines (Perform), not only play. Set before it starts.
    static var listens = true

    static func activate() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay])
        }
        try session.setActive(true)
        #elseif os(watchOS)
        // The watch's own speaker and microphone, or headphones for the sound if some are
        // connected (as on the phone, your lines are still heard by the watch itself). Not the
        // "long-form" route music apps use: that one refuses to play without headphones.
        // Listen only plays, and says so, so the microphone is never asked for.
        let session = AVAudioSession.sharedInstance()
        let category: AVAudioSession.Category = listens ? .playAndRecord : .playback
        if session.category != category {
            try session.setCategory(category, mode: .default, options: listens ? [.allowBluetoothA2DP] : [])
        }
        try session.setActive(true)
        #endif
        isActive = true
    }

    /// Hands the speaker back, so music paused by a rehearsal can carry on.
    static func deactivate() {
        isActive = false
        #if os(iOS) || os(watchOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    /// Calls `began` when a phone call, an alarm or another app takes over the audio.
    static func onInterruption(_ began: @escaping @MainActor () -> Void) -> NSObjectProtocol? {
        #if os(iOS) || os(watchOS)
        return NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let type = raw.flatMap { AVAudioSession.InterruptionType(rawValue: $0) }
            guard type == .began else { return }
            MainActor.assumeIsolated { began() }
        }
        #else
        return nil
        #endif
    }
}
