import AVFoundation

/// Microphone permission, asked for the first time it's needed.
nonisolated enum Microphone {
    static func requestAccess() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .undetermined: return await AVAudioApplication.requestRecordPermission()
        default: return false
        }
    }
}
