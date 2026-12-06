import CryptoKit
import Foundation
import KokoroVoice
import LineLearnerCore

/// Breeze TTS 2, run on this Mac by MLX Audio in a private Python the app sets up.
///
/// Breeze has no fixed voices: it designs one from a description. So there's one "voice", From
/// casting note: each character's voice is designed once from their casting note (plus age and
/// gender), saved as a short reference clip, and every line is then cloned from that clip, which
/// keeps the voice the same from line to line. Each character's design is seeded by who they are,
/// so two characters with the same description still sound different; ↻ in the Cast panel moves
/// a character to another design for the same note. Parentheticals direct their line's delivery.
nonisolated struct BreezeProvider: SpeechProvider {
    static let providerID = "breeze"
    var id: String { Self.providerID }
    var displayName: String { "Breeze TTS 2 (on this Mac)" }
    /// Kept compressed, like every other voice's clips (`ClipEncoding`): Breeze writes WAV, which
    /// is encoded as it arrives. (Clips from before are `.wav`, and adopted: see `VoiceService.cachedURL`.)
    var fileExtension: String { "caf" }
    static let legacyFileExtension = "wav"
    var isReady: Bool { LocalModelCatalog.isInstalled(LocalModelCatalog.breeze) }
    var setupLabel: String { "Download Breeze TTS 2…" }
    /// The casting note designs the voice and directions shape the line: both change the sound.
    func usesInstructions(for request: SpeechRequest) -> Bool { true }

    /// The one voice Breeze offers: designed from the character's description.
    static let designedVoiceID = "design"
    static let designedVoiceName = "From casting note"

    func voices() async throws -> [VoiceInfo] {
        guard isReady else { throw BreezeError.notInstalled }
        return [VoiceInfo(id: Self.designedVoiceID, name: Self.designedVoiceName, quality: 1,
                          detail: "designed from the character's description, age and gender")]
    }

    /// Which design for the same description: 1 at first, then 2, 3… after ↻.
    /// ("take-N" is how the first version of this feature stored it.)
    static func variant(of voiceID: String) -> Int {
        Int(voiceID.split(whereSeparator: { $0 == "-" || $0 == "|" }).last ?? "") ?? 1
    }

    /// The saved choice for a character, with a different design for the same description.
    static func nextVariant(_ voice: VoiceSelection) -> VoiceSelection {
        var v = voice
        v.voiceID = "\(designedVoiceID)-\(variant(of: voice.voiceID) + 1)"
        v.displayName = designedVoiceName
        return v
    }

    /// The voice as rendered: tied to one character (`owner`), so characters who share a
    /// description get their own designs. Cached audio is keyed by this.
    static func personal(_ voice: VoiceSelection, owner: String) -> VoiceSelection {
        guard voice.providerID == providerID else { return voice }
        var v = voice
        v.voiceID = "\(designedVoiceID)|\(owner)|\(variant(of: voice.voiceID))"
        v.displayName = designedVoiceName
        return v
    }

    /// A stable seed for a personal voice (FNV-1a: the same in every launch, unlike `hashValue`).
    static func seed(for voiceID: String) -> Int {
        var hash: UInt32 = 2_166_136_261
        for byte in voiceID.utf8 { hash = (hash ^ UInt32(byte)) &* 16_777_619 }
        return Int(hash & 0x7FFF_FFFF)
    }

    func synthesize(_ request: SpeechRequest, to url: URL) async throws {
        guard isReady else { throw BreezeError.notInstalled }
        let description = Self.designPrompt(request.persona)
        let reference = try await BreezeEngine.shared.reference(description: description, seed: Self.seed(for: request.voice.voiceID))
        var text = request.text
        var instruct: String?
        if let direction = request.direction?.trimmingCharacters(in: .whitespaces), !direction.isEmpty {
            text = Self.events(in: direction).map { "(\($0)) " }.joined() + text
            instruct = "Deliver this line \(direction)."
        }
        let wav = url.deletingLastPathComponent().appendingPathComponent(".breeze-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        try await BreezeEngine.shared.render(.init(text: text, out: wav.path, instruct: instruct, ref_audio: reference.path,
                                                   ref_text: Self.referenceText, cfg_scale: instruct == nil ? nil : 4))
        try await Task.detached(priority: .userInitiated) { try ClipEncoding.encode(wav, to: url) }.value
    }

    // MARK: Voice design

    /// Spoken once per voice, then used as the reference every line is cloned from.
    static let referenceText = "Hello there. This is how I sound when I speak my lines, calmly and clearly."

    static var voicesDirectory: URL { LocalModelCatalog.directory.appendingPathComponent("breeze-voices", isDirectory: true) }

    /// The instruction a voice is designed from.
    static func designPrompt(_ persona: String?) -> String {
        var description = persona?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if description.isEmpty { description = "a clear, natural adult voice" }
        var prompt = description.prefix(1).uppercased() + description.dropFirst()
        if !prompt.hasSuffix(".") { prompt += "." }
        if !prompt.lowercased().contains("accent"), let accent = localAccent { prompt += " \(accent) accent." }
        return prompt + " A natural, expressive voice, speaking clearly."
    }

    /// The user's own accent, unless a casting note says otherwise.
    static var localAccent: String? {
        switch Locale.current.region?.identifier {
        case "US": "American"
        case "GB": "British"
        case "AU": "Australian"
        case "IE": "Irish"
        case "CA": "Canadian"
        case "NZ": "New Zealand"
        default: nil
        }
    }

    /// Sounds Breeze can perform inline, found in a direction such as "(laughing)".
    static func events(in direction: String) -> [String] {
        let d = direction.lowercased()
        var events: [String] = []
        if d.contains("laugh") || d.contains("giggl") || d.contains("chuckl") { events.append("laugh") }
        if d.contains("sigh") { events.append("sigh") }
        if d.contains("cough") { events.append("cough") }
        if d.contains("clears throat") || d.contains("clearing throat") || d.contains("clearing his throat") || d.contains("clearing her throat") {
            events.append("clears throat")
        }
        return events
    }
}

enum BreezeError: LocalizedError {
    case notInstalled, engine(String)
    var errorDescription: String? {
        switch self {
        case .notInstalled: "Breeze TTS 2 isn't downloaded yet. Download it in Settings → Voices."
        case .engine(let message): message
        }
    }
}

/// Runs the Breeze worker (a Python process) and hands it lines one at a time. The model loads
/// once (~20 s) and stays loaded while lines keep coming; after a few idle minutes the worker
/// quits to give its memory back.
actor BreezeEngine {
    static let shared = BreezeEngine()

    struct Job: Encodable {
        var id = 0
        var text: String
        var out: String
        var instruct: String?
        var ref_audio: String?
        var ref_text: String?
        var cfg_scale: Double?
        var seed: Int?
    }

    private struct Reply: Decodable {
        var id: Int?
        var ok: Bool?
        var error: String?
        var ready: Bool?
    }

    private var process: Process?
    private var input: FileHandle?
    private var readyWaiters: [CheckedContinuation<Void, Error>] = []
    private var isReady = false
    private var pending: [Int: CheckedContinuation<Void, Error>] = [:]
    private var nextID = 1
    private var busy = 0
    private var lastUse = Date()
    private var idleTask: Task<Void, Never>?
    private var designing: [String: Task<URL, Error>] = [:]
    private let idleLimit: TimeInterval = 300

    var isRunning: Bool { process?.isRunning == true }

    /// The saved reference clip for a designed voice, designing it first if needed (once, even
    /// when several lines ask at the same time).
    func reference(description: String, seed: Int) async throws -> URL {
        let key = String(SHA256.hash(data: Data("\(description)\u{1F}\(seed)".utf8)).hexString.prefix(32))
        let url = BreezeProvider.voicesDirectory.appendingPathComponent("\(key).wav")
        if FileManager.default.fileExists(atPath: url.path) { return url }
        if let running = designing[key] { return try await running.value }
        let task = Task<URL, Error> {
            try FileManager.default.createDirectory(at: BreezeProvider.voicesDirectory, withIntermediateDirectories: true)
            let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".wav")
            do {
                try await self.render(Job(text: BreezeProvider.referenceText, out: temp.path, instruct: description, cfg_scale: 4, seed: seed))
                try FileManager.default.moveItem(at: temp, to: url)
            } catch {
                try? FileManager.default.removeItem(at: temp)
                throw error
            }
            return url
        }
        designing[key] = task
        defer { designing[key] = nil }
        return try await task.value
    }

    func render(_ job: Job) async throws {
        try await start()
        var job = job
        job.id = nextID
        nextID += 1
        busy += 1
        lastUse = Date()
        defer { busy -= 1; lastUse = Date(); scheduleStop() }
        let line = try JSONEncoder().encode(job) + Data("\n".utf8)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            pending[job.id] = continuation
            do { try input?.write(contentsOf: line) } catch {
                pending[job.id] = nil
                continuation.resume(throwing: BreezeError.engine("Couldn't reach Breeze's speech engine."))
            }
        }
    }

    /// Starts the worker if it isn't running, and waits until the model has loaded.
    private func start() async throws {
        if isReady, process?.isRunning == true { return }
        if process == nil { try launch() }
        try await withCheckedThrowingContinuation { readyWaiters.append($0) }
    }

    private func launch() throws {
        let runtime = LocalModelCatalog.folder(LocalModelCatalog.breezeRuntime)
        let weights = LocalModelCatalog.folder(LocalModelCatalog.breezeWeights)
        let python = runtime.appendingPathComponent("env/bin/python")
        guard FileManager.default.fileExists(atPath: python.path) else { throw BreezeError.notInstalled }
        // Written fresh each launch, so the worker always matches this version of the app.
        let script = runtime.appendingPathComponent("breeze_worker.py")
        try Self.workerScript.write(to: script, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = python
        process.arguments = [script.path, weights.path]
        process.environment = [
            "PATH": "/usr/bin:/bin", "HOME": runtime.path, "PYTHONUNBUFFERED": "1", "PYTHONNOUSERSITE": "1",
            "HF_HUB_OFFLINE": "1", "TRANSFORMERS_OFFLINE": "1", "HF_HOME": runtime.appendingPathComponent("hf").path,
            "TOKENIZERS_PARALLELISM": "false",
        ]
        let stdin = Pipe(), stdout = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        let log = LocalModelCatalog.directory.appendingPathComponent("breeze-worker.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        process.standardError = (try? FileHandle(forWritingTo: log)) ?? FileHandle.nullDevice
        process.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            Task { await self?.exited(status: status) }
        }
        try process.run()
        self.process = process
        self.input = stdin.fileHandleForWriting
        isReady = false
        let output = stdout.fileHandleForReading
        Task.detached { [weak self] in
            do {
                for try await line in output.bytes.lines { await self?.received(line) }
            } catch {}
        }
    }

    private func received(_ line: String) {
        guard let data = line.data(using: .utf8), let reply = try? JSONDecoder().decode(Reply.self, from: data) else { return }
        if reply.ready == true {
            isReady = true
            let waiters = readyWaiters
            readyWaiters = []
            waiters.forEach { $0.resume() }
            return
        }
        guard let id = reply.id, let continuation = pending.removeValue(forKey: id) else { return }
        if reply.ok == true {
            continuation.resume()
        } else {
            continuation.resume(throwing: BreezeError.engine("Breeze couldn't read this line: \(reply.error ?? "unknown error")"))
        }
    }

    private func exited(status: Int32) {
        let wasReady = isReady
        process = nil
        input = nil
        isReady = false
        let message = wasReady
            ? "Breeze's speech engine stopped unexpectedly (\(status)). It restarts on the next line."
            : "Breeze's speech engine couldn't start (\(status)). If this keeps happening, delete and download Breeze again in Settings → Voices."
        readyWaiters.forEach { $0.resume(throwing: BreezeError.engine(message)) }
        readyWaiters = []
        pending.values.forEach { $0.resume(throwing: BreezeError.engine(message)) }
        pending = [:]
    }

    private func scheduleStop() {
        idleTask?.cancel()
        idleTask = Task { [idleLimit] in
            try? await Task.sleep(for: .seconds(idleLimit))
            guard !Task.isCancelled else { return }
            self.stopIfIdle()
        }
    }

    private func stopIfIdle() {
        guard busy == 0, pending.isEmpty, Date().timeIntervalSince(lastUse) >= idleLimit - 1 else { return }
        stop()
    }

    /// Quits the worker now (idle, or the model is being deleted).
    func stop() {
        idleTask?.cancel()
        if let input { try? input.write(contentsOf: Data("{\"cmd\":\"quit\"}\n".utf8)) }
        process?.terminate()
        process = nil
        input = nil
        isReady = false
    }

    // MARK: Worker

    static let workerScript = #"""
    """Greenroom's Breeze TTS 2 worker. Loads the model once, then renders requests.

    Protocol: one JSON object per line on stdin; one JSON reply per line on stdout.
      {"id": 1, "text": "...", "out": "/path.wav", "instruct": "...", "ref_audio": "/ref.wav",
       "ref_text": "...", "cfg_scale": 4.0, "seed": 7}
      -> {"id": 1, "ok": true, "seconds": 2.1, "elapsed": 3.4}  or  {"id": 1, "ok": false, "error": "..."}
    The first line written is {"ready": true, "load_seconds": ...} once the model has loaded.
    """
    import json
    import os
    import sys
    import time
    import traceback

    os.environ.setdefault("HF_HUB_OFFLINE", "1")
    os.environ.setdefault("TRANSFORMERS_OFFLINE", "1")

    import numpy as np
    from scipy.io import wavfile


    def reply(obj):
        sys.stdout.write(json.dumps(obj) + "\n")
        sys.stdout.flush()


    def main():
        model_dir = sys.argv[1]
        started = time.time()
        from mlx_audio.tts import load
        import mlx.core as mx

        model = load(model_dir)
        reply({"ready": True, "load_seconds": round(time.time() - started, 2)})

        for raw in sys.stdin:
            raw = raw.strip()
            if not raw:
                continue
            request = {}
            try:
                request = json.loads(raw)
                if request.get("cmd") == "quit":
                    break
                t0 = time.time()
                kwargs = {"text": request["text"], "split_pattern": None}
                for key in ("instruct", "ref_audio", "ref_text", "cfg_scale", "seed", "temperature"):
                    if request.get(key) is not None:
                        kwargs[key] = request[key]
                chunks = [np.array(r.audio, dtype=np.float32) for r in model.generate(**kwargs)]
                audio = np.concatenate(chunks) if chunks else np.zeros(0, dtype=np.float32)
                if audio.size == 0:
                    raise RuntimeError("no audio was produced")
                # Ease out the last 15 ms: audio that stops mid-wave ends on an audible click.
                fade = min(audio.size, int(model.sample_rate * 0.015))
                audio[-fade:] *= np.linspace(1.0, 0.0, fade, dtype=np.float32)
                wavfile.write(request["out"], model.sample_rate, audio)
                mx.clear_cache()
                reply({"id": request.get("id"), "ok": True,
                       "seconds": round(audio.size / model.sample_rate, 3), "elapsed": round(time.time() - t0, 3)})
            except Exception as error:  # report it and keep serving
                traceback.print_exc(file=sys.stderr)
                reply({"id": request.get("id"), "ok": False, "error": f"{type(error).__name__}: {error}"})


    if __name__ == "__main__":
        main()
    """#
}
