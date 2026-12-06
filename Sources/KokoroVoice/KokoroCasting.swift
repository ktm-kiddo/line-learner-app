import AVFoundation
import Foundation
import LineLearnerCore

public extension KokoroVoices {
    /// The voices as casting sees them.
    static let offered: [ScriptCasting.Voice] = all.map {
        ScriptCasting.Voice(id: $0.id, name: $0.name, gender: $0.isFemale ? .female : .male, age: .adult, quality: $0.quality,
                            locale: $0.locale, description: $0.style)
    }

    /// A Kokoro voice for every character (or, with `onlyUncast`, for those without one), and the narrator.
    static func cast(_ script: Script, onlyUncast: Bool = false) -> ScriptCasting.Result {
        ScriptCasting.cast(script: script, voices: offered, providerID: providerID, supportsPitch: true, onlyUncast: onlyUncast)
    }

    /// Whether a voice chosen for a character is one of Kokoro's.
    static func isKokoro(_ selection: VoiceSelection?) -> Bool {
        guard let selection else { return false }
        return [providerID, "custom"].contains(selection.providerID) && voice(selection.voiceID) != nil
    }
}

/// Raises or lowers a clip's pitch without changing its speed, offline: how characters who have
/// to share a voice are told apart (and a pitch set by hand on the Mac).
public enum KokoroPitch {
    public static func shift(_ source: URL, to destination: URL, pitch: Double) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".pitch-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            // Written as a compressed clip (`ClipEncoding`), in the format the engine renders.
            let output = try ClipEncoding.create(temp, format: format)
            let engine = AVAudioEngine()
            let player = AVAudioPlayerNode()
            let shifter = AVAudioUnitTimePitch()
            shifter.pitch = Float(1200 * log2(min(2, max(0.5, pitch)))) // cents
            shifter.overlap = 32 // most overlap = smoothest pitch shift (the default is 8)
            engine.attach(player)
            engine.attach(shifter)
            engine.connect(player, to: shifter, format: format)
            engine.connect(shifter, to: engine.mainMixerNode, format: format)
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
            try engine.start()
            player.scheduleFile(input, at: nil, completionHandler: nil)
            player.play()
            guard let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: engine.manualRenderingMaximumFrameCount) else {
                throw KokoroError.engine("Couldn't prepare Kokoro's audio.")
            }
            // The length of the source plus a short tail for the effect to flush.
            let total = input.length + AVAudioFramePosition(format.sampleRate * 0.15)
            while engine.manualRenderingSampleTime < total {
                let remaining = AVAudioFrameCount(total - engine.manualRenderingSampleTime)
                guard try engine.renderOffline(min(buffer.frameCapacity, remaining), to: buffer) == .success else { break }
                try output.write(from: buffer)
            }
            player.stop()
            engine.stop()
            try ClipEncoding.finish(output)
        }
        try? FileManager.default.removeItem(at: destination)
        try FileManager.default.moveItem(at: temp, to: destination)
    }
}
