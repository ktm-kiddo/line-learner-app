import AVFoundation
import Foundation

/// On iOS, playback and the microphone share one audio session, which has to be set up for both
/// before either starts. (macOS has no session; there these do nothing.)
///
/// - `playAndRecord`, so the cast's lines and listening for yours can follow each other directly.
/// - `defaultToSpeaker`: otherwise iOS plays a recording session through the earpiece, as if on a call.
/// - `allowBluetoothA2DP` (not hands-free Bluetooth): AirPods keep full-quality sound, and your
///   lines are heard through the phone's microphone, rather than the whole session dropping to
///   phone-call quality whenever the microphone opens.
enum AudioSession {
    static func activate() throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        if session.category != .playAndRecord {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP, .allowAirPlay])
        }
        try session.setActive(true)
        #endif
    }

    /// Hands the speaker back, so music paused by a rehearsal can carry on.
    static func deactivate() {
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    /// Calls `began` when a phone call, an alarm or another app takes over the audio.
    static func onInterruption(_ began: @escaping @MainActor () -> Void) -> NSObjectProtocol? {
        #if os(iOS)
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
