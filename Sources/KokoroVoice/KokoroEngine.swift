import AVFoundation
import Foundation
import SherpaOnnxC
#if os(iOS)
import UIKit
#endif

public enum KokoroError: LocalizedError {
    case notInstalled, unknownVoice(String), engine(String)
    public var errorDescription: String? {
        switch self {
        case .notInstalled: "Kokoro's voices aren't downloaded yet."
        case .unknownVoice(let id): "Kokoro has no voice called “\(id)”."
        case .engine(let message): message
        }
    }
}

/// Kokoro-82M, run on this device by sherpa-onnx (linked into the app). Free, private, offline.
///
/// Owns the loaded model: one at a time, lines rendered one after another on a queue of their
/// own (a render is a long synchronous call), unloaded after a few idle minutes to give its
/// memory back.
public final class KokoroEngine: @unchecked Sendable {
    public static let shared = KokoroEngine()

    private let queue = DispatchQueue(label: "org.linelearner.kokoro", qos: .userInitiated)
    // All below: only on `queue`.
    private var tts: OpaquePointer?
    private var loaded: URL?
    private var lastUse = Date()
    private var unloadCheck: DispatchWorkItem?
    /// Seconds without a render before the model is unloaded.
    private let idleLimit: TimeInterval

    public init(idleLimit: TimeInterval = KokoroEngine.defaultIdleLimit) {
        self.idleLimit = idleLimit
        #if os(iOS)
        // Short of memory: give the model's back now (it loads again in about a second).
        memoryWarnings = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification,
                                                                object: nil, queue: nil) { [weak self] _ in
            guard let self else { return }
            self.queue.async { self.destroy() }
        }
        #endif
    }

    #if os(iOS)
    private var memoryWarnings: NSObjectProtocol?
    #endif

    /// A phone has less memory to lend than a Mac.
    public static var defaultIdleLimit: TimeInterval {
        #if os(macOS)
        300
        #else
        90
        #endif
    }

    /// A line waiting to be rendered, and everyone waiting for it.
    private struct Job {
        var text: String
        var speaker: KokoroVoice
        var speed: Double
        var url: URL
        var model: URL
        var compressed: Bool
        var waiting: [CheckedContinuation<Void, Error>]
    }
    /// How soon a line is wanted.
    public enum Priority: Int, Sendable {
        /// About to be played.
        case now
        /// Coming up in the rehearsal: dropped by `cancelAhead` if the rehearsal moves elsewhere.
        case soon
        /// A whole script being prepared: made only when nothing in the rehearsal is waiting.
        case later
    }

    private let lock = NSLock()
    /// Under `lock`: what's waiting, by priority (`Priority.rawValue`), each in the order asked.
    private var queues: [[Job]] = [[], [], []]

    /// Renders a line to a mono CAF file at `url` (written whole, or not at all). `speed` is
    /// Kokoro's own speaking rate (better than stretching the audio afterwards). Lines render one
    /// at a time, sooner ones first (see `Priority`). Asking for a file that's already waiting
    /// joins that render rather than adding another, and moves it up if it's wanted sooner. The file is a
    /// compressed clip (`ClipEncoding`), or, with `compressed` false, uncompressed: for a file
    /// that's only a step on the way to another (pitch-shifted), so it isn't encoded twice.
    public func render(_ text: String, voice: String, speed: Double, to url: URL, priority: Priority = .now, compressed: Bool = true,
                       model: URL = KokoroModel.installed?.folder ?? KokoroModel.standard.folder) async throws {
        guard let speaker = KokoroVoices.voice(voice) else { throw KokoroError.unknownVoice(voice) }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            lock.withLock {
                if let (q, i) = find(url) {
                    queues[q][i].waiting.append(continuation)
                    if priority.rawValue < q { queues[priority.rawValue].append(queues[q].remove(at: i)) }
                } else {
                    queues[priority.rawValue].append(Job(text: text, speaker: speaker, speed: speed, url: url, model: model,
                                                         compressed: compressed, waiting: [continuation]))
                }
            }
            queue.async { self.renderNext() }
        }
    }

    /// Where a line is waiting (under `lock`).
    private func find(_ url: URL) -> (queue: Int, index: Int)? {
        for q in queues.indices { if let i = queues[q].firstIndex(where: { $0.url == url }) { return (q, i) } }
        return nil
    }

    /// Moves a line that's waiting to the front: it's about to be played.
    public func hurry(_ url: URL) {
        lock.withLock {
            if let (q, i) = find(url), q > 0 { queues[0].append(queues[q].remove(at: i)) }
        }
    }

    /// Drops the lines wanted `soon` (the rehearsal moved somewhere else). Lines being prepared stay.
    public func cancelAhead() {
        let dropped = lock.withLock { () -> [Job] in
            defer { queues[Priority.soon.rawValue] = [] }
            return queues[Priority.soon.rawValue]
        }
        for job in dropped { job.waiting.forEach { $0.resume(throwing: CancellationError()) } }
    }

    /// Drops the lines wanted `later` (preparing a script was stopped).
    public func cancelLater() {
        let dropped = lock.withLock { () -> [Job] in
            defer { queues[Priority.later.rawValue] = [] }
            return queues[Priority.later.rawValue]
        }
        for job in dropped { job.waiting.forEach { $0.resume(throwing: CancellationError()) } }
    }

    private func renderNext() {
        // The job stays listed while it renders, so the same line asked for meanwhile joins it.
        guard let job = lock.withLock({ queues.lazy.compactMap(\.first).first }) else { return }
        let result = Result {
            let temp = job.url.deletingLastPathComponent().appendingPathComponent(".kokoro-\(UUID().uuidString).caf")
            defer { try? FileManager.default.removeItem(at: temp) }
            // Made already, by a render that was dropped from the list as it finished.
            if FileManager.default.fileExists(atPath: job.url.path) { return }
            try generate(job.text, speaker: job.speaker, speed: job.speed, to: temp, model: job.model, compressed: job.compressed)
            try? FileManager.default.removeItem(at: job.url)
            try FileManager.default.moveItem(at: temp, to: job.url)
        }
        let waiting = lock.withLock { () -> [CheckedContinuation<Void, Error>] in
            guard let (q, i) = find(job.url) else { return [] } // dropped while rendering: its waiters were already told
            return queues[q].remove(at: i).waiting
        }
        waiting.forEach { $0.resume(with: result) }
    }

    /// Frees the model now (it's being deleted, or the system is short of memory).
    public func unload() async {
        await withCheckedContinuation { continuation in
            queue.async {
                self.destroy()
                continuation.resume()
            }
        }
    }

    private func generate(_ text: String, speaker: KokoroVoice, speed: Double, to url: URL, model: URL, compressed: Bool) throws {
        let tts = try load(model)
        lastUse = Date()
        defer { scheduleUnload() }
        // British voices are phonemised as British English; American ones use Kokoro's US lexicon.
        let extra = speaker.isBritish ? #"{"lang":"en"}"# : "" // espeak-ng: "en" is British, "en-US" American
        let audio: UnsafePointer<SherpaOnnxGeneratedAudio>? = extra.withCString { extraPointer in
            var config = SherpaOnnxGenerationConfig()
            config.silence_scale = 0.2
            config.speed = Float(max(0.5, min(2, speed)))
            config.sid = speaker.speakerID
            config.num_steps = 0
            config.extra = extra.isEmpty ? nil : extraPointer
            return SherpaOnnxOfflineTtsGenerateWithConfig(tts, text, &config, nil, nil)
        }
        guard let audio, audio.pointee.n > 0, let samples = audio.pointee.samples else {
            if let audio { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }
            throw KokoroError.engine("Kokoro couldn't read this line aloud.")
        }
        defer { SherpaOnnxDestroyOfflineTtsGeneratedAudio(audio) }
        let count = Int(audio.pointee.n)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: Double(audio.pointee.sample_rate), channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else {
            throw KokoroError.engine("Couldn't prepare Kokoro's audio.")
        }
        buffer.frameLength = AVAudioFrameCount(count)
        buffer.floatChannelData![0].update(from: samples, count: count)
        if compressed {
            try ClipEncoding.write(buffer, to: url)
        } else {
            let file = try AVAudioFile(forWriting: url, settings: format.settings)
            try file.write(from: buffer)
        }
    }

    /// Loads the model on first use (or again, if a different one is asked for).
    private func load(_ model: URL) throws -> OpaquePointer {
        if let tts, loaded == model { return tts }
        destroy()
        func path(_ name: String) -> String { model.appendingPathComponent(name).path }
        guard FileManager.default.fileExists(atPath: path(KokoroModel.modelFile(in: model))) else { throw KokoroError.notInstalled }
        // sherpa copies these strings while creating the engine, so they only need to outlive the call.
        let strings = [path(KokoroModel.modelFile(in: model)), path("voices.bin"), path("tokens.txt"), path("espeak-ng-data"),
                       path("lexicon-us-en.txt"), "", "", "cpu"].map { strdup($0)! }
        defer { strings.forEach { free($0) } }
        var config = SherpaOnnxOfflineTtsConfig()
        config.model.kokoro.model = UnsafePointer(strings[0])
        config.model.kokoro.voices = UnsafePointer(strings[1])
        config.model.kokoro.tokens = UnsafePointer(strings[2])
        config.model.kokoro.data_dir = UnsafePointer(strings[3])
        config.model.kokoro.lexicon = UnsafePointer(strings[4])
        config.model.kokoro.dict_dir = UnsafePointer(strings[5])
        config.model.kokoro.lang = UnsafePointer(strings[6])
        config.model.kokoro.length_scale = 1
        config.model.provider = UnsafePointer(strings[7])
        config.model.num_threads = Int32(Self.threads)
        config.model.debug = 0
        config.max_num_sentences = 1
        config.silence_scale = 0.2
        guard let created = SherpaOnnxCreateOfflineTts(&config) else {
            throw KokoroError.engine("Kokoro's voices couldn't be loaded. Try deleting and downloading them again.")
        }
        tts = created
        loaded = model
        return created
    }

    /// One thread per performance core (efficiency cores only slow a render down), within 2…6.
    /// (`LL_KOKORO_THREADS` sets it, to try a Mac at a phone's two.)
    static let threads: Int = {
        if let set = ProcessInfo.processInfo.environment["LL_KOKORO_THREADS"].flatMap(Int.init) { return max(1, set) }
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        if sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0) != 0 || cores <= 0 {
            cores = Int32(ProcessInfo.processInfo.activeProcessorCount / 2)
        }
        return max(2, min(6, Int(cores)))
    }()

    private func destroy() {
        unloadCheck?.cancel()
        if let tts { SherpaOnnxDestroyOfflineTts(tts) }
        tts = nil
        loaded = nil
    }

    private func scheduleUnload() {
        unloadCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in
            guard let self, Date().timeIntervalSince(self.lastUse) >= self.idleLimit - 1 else { return }
            self.destroy()
        }
        unloadCheck = check
        queue.asyncAfter(deadline: .now() + idleLimit, execute: check)
    }
}
