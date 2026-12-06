import AVFoundation
import Foundation
import Observation
import LineLearnerCore

/// Recorded takes, made in the app, that play in place of a synthesised voice.
///
/// A recording is filed exactly like a rendered clip — a speech request with its own "voice"
/// (who says it) and text — so everything that handles clips handles recordings too: playback,
/// speed changes, silence trimming, loudness levelling, export, Prepare Audio and shared
/// packages. It lives in Application Support rather than Caches, because unlike a rendered clip
/// it can't be made again, and deleting a script's audio or clearing the cache leaves it alone.
/// A line whose words change no longer matches its take and goes back to the character's voice.
nonisolated struct RecordingProvider: SpeechProvider {
    static let providerID = "recorded"
    var id: String { Self.providerID }
    var displayName: String { "Recording" }
    var fileExtension: String { "caf" }
    var isReady: Bool { true }
    func voices() async throws -> [VoiceInfo] { [] }
    func synthesize(_ request: SpeechRequest, to url: URL) async throws {
        throw NSError(domain: "LineLearner", code: 404, userInfo: [NSLocalizedDescriptionKey: "This line hasn't been recorded."])
    }
}

extension VoiceService {
    static let recordingsDirectory: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LineLearner/Recordings", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// The request a take of this text, by this speaker, is filed under.
    func recordingRequest(for speaker: Speaker, text: String) -> SpeechRequest {
        let owner = switch speaker {
        case .narrator: "narrator"
        case .character(let id): id.uuidString
        }
        return SpeechRequest(text: SpeechText.forVoice(text), voice: VoiceSelection(providerID: RecordingProvider.providerID, voiceID: owner,
                                                                                    displayName: "Recording"), direction: nil, persona: nil)
    }

    /// The take for a line of the script, recorded or not: dialogue for its speaker, a stage
    /// direction for the narrator. Nil for lines that are never spoken.
    func recordingRequest(forBlock block: Block) -> SpeechRequest? {
        switch block.kind {
        case .dialogue:
            guard let id = block.characterID, !block.spokenText.isEmpty else { return nil }
            return recordingRequest(for: .character(id), text: block.spokenText)
        case .direction:
            guard !block.spokenText.isEmpty, StageBusiness.pauseDuration(block.spokenText) == nil else { return nil }
            return recordingRequest(for: .narrator, text: block.spokenText)
        default:
            return nil
        }
    }

    func recording(forBlock block: Block) -> URL? {
        _ = recordingsVersion // views asking this redraw when a take is saved or removed
        return recordingRequest(forBlock: block).flatMap(cachedURL)
    }

    /// Whether a line has a take, for drawing it: from a listing of the recordings folder made
    /// once per change, not a file-system check every time a line of a long script is drawn.
    func hasRecording(forBlock block: Block) -> Bool {
        let version = recordingsVersion // redraws when a take is saved or removed
        guard let request = recordingRequest(forBlock: block) else { return false }
        if recordedNames.version != version {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: Self.recordingsDirectory.path)) ?? []
            recordedNames = (version, Set(names))
        }
        return recordedNames.names.contains(fileURL(for: request).lastPathComponent)
    }

    /// Files a finished take for a line, replacing any earlier one (and its sped-up copies).
    func saveRecording(_ take: URL, for request: SpeechRequest) throws {
        let target = fileURL(for: request)
        removeSpeedCopies(of: target)
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: take)
        } else {
            try FileManager.default.moveItem(at: take, to: target)
        }
        recordingsVersion += 1
    }

    func deleteRecording(for request: SpeechRequest) {
        guard let url = cachedURL(for: request) else { return }
        removeSpeedCopies(of: url)
        try? FileManager.default.removeItem(at: url)
        recordingsVersion += 1
    }

    /// Merging characters: takes of the merged character's lines become the other one's.
    func moveRecordings(of lines: [Block], from old: UUID, to new: UUID) {
        for block in lines where block.characterID == old {
            let from = recordingRequest(for: .character(old), text: block.spokenText)
            let to = recordingRequest(for: .character(new), text: block.spokenText)
            guard let url = cachedURL(for: from), cachedURL(for: to) == nil else { continue }
            removeSpeedCopies(of: url)
            try? FileManager.default.moveItem(at: url, to: fileURL(for: to))
        }
        recordingsVersion += 1
    }

    func removeSpeedCopies(of clip: URL) {
        let stem = clip.deletingPathExtension().lastPathComponent
        let copies = (try? FileManager.default.contentsOfDirectory(at: speedDirectory, includingPropertiesForKeys: nil)) ?? []
        for copy in copies where copy.lastPathComponent.hasPrefix(stem + "@") { try? FileManager.default.removeItem(at: copy) }
    }
}

/// Records one take from the microphone, in full quality (48 kHz, 24-bit, uncompressed).
@Observable
final class LineRecorder {
    private(set) var isRecording = false
    private(set) var level: Double = 0
    private(set) var elapsed: TimeInterval = 0
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var meterTask: Task<Void, Never>?

    func start() throws {
        cancel()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("take-\(UUID().uuidString).caf")
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 24,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
        ]
        let recorder = try AVAudioRecorder(url: url, settings: settings)
        recorder.isMeteringEnabled = true
        guard recorder.record() else {
            throw NSError(domain: "LineLearner", code: 1, userInfo: [NSLocalizedDescriptionKey: "The microphone couldn't start recording."])
        }
        self.recorder = recorder
        isRecording = true
        elapsed = 0
        meterTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self, let recorder = self.recorder else { return }
                recorder.updateMeters()
                // -50 dB (silence) … 0 dB (loud), eased so ordinary speech moves the meter well.
                let db = Double(recorder.averagePower(forChannel: 0))
                self.level = pow(max(0, min(1, (db + 50) / 50)), 1.6)
                self.elapsed = recorder.currentTime
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }

    /// Stops and returns the take, or nil when it was too short to be a line (a slip of the key).
    func stop() -> URL? {
        guard let recorder else { return nil }
        let duration = recorder.currentTime
        recorder.stop()
        finish()
        guard duration >= 0.3 else { try? FileManager.default.removeItem(at: recorder.url); return nil }
        return recorder.url
    }

    func cancel() {
        guard let recorder else { return }
        recorder.stop()
        try? FileManager.default.removeItem(at: recorder.url)
        finish()
    }

    private func finish() {
        meterTask?.cancel()
        meterTask = nil
        recorder = nil
        isRecording = false
        level = 0
    }
}
