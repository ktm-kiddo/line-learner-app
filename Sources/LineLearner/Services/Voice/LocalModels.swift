import CryptoKit
import Foundation
import Observation

/// A voice model that runs entirely on this Mac, downloaded when the user asks for it.
nonisolated struct LocalModel: Identifiable, Sendable {
    /// One piece of a model's installation, kept in its own folder under the models folder.
    /// Parts shared between models (the same engine) share a folder and are installed once.
    struct Part: Sendable {
        enum Source: Sendable {
            /// A .tar.bz2 or .tar.gz, checked against its SHA-256; `root` inside it becomes the folder.
            case archive(url: URL, sha256: String, root: String)
            /// Files fetched one by one (a Hugging Face repository at a pinned revision). Large
            /// files are checked against their SHA-256, the rest against their size.
            case files(base: URL, files: [File])
            /// A private Python built with the `uv` tool from `uvPart`, with exactly these packages.
            case python(version: String, packages: [String], uvPart: String)
        }
        struct File: Sendable {
            var path: String
            var bytes: Int64
            var sha256: String? = nil
        }

        var name: String
        var source: Source
        /// Download size, for progress and the button.
        var bytes: Int64
        var folder: String
        /// Files that must be there for the part to count as installed.
        var required: [String]
    }

    struct License: Sendable {
        var name: String
        var url: URL
        /// What the user agrees to, in a sentence.
        var summary: String
    }

    var id: String
    /// The voice provider it powers.
    var providerID: String
    /// SF Symbol and the two character colours of its icon.
    var symbol = "waveform"
    var colors = (1, 4)
    /// Where it comes from, in a sentence, for the card before downloading.
    var origin = ""
    var name: String
    var tagline: String
    var facts: [String]
    var credit: String
    var parts: [Part]
    /// A licence the user must accept before downloading, when it isn't a plain open-source one.
    var license: License? = nil
    /// A note shown on the card (for example how fast it renders).
    var note: String? = nil
    /// Memory the model needs to run well, in GB.
    var minimumMemoryGB: Int? = nil
    /// Why this Mac can't run it, if it can't.
    var unsupportedReason: String? {
        guard let minimumMemoryGB else { return nil }
        let gb = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
        guard gb < Double(minimumMemoryGB) - 0.5 else { return nil }
        return "\(name) needs a Mac with at least \(minimumMemoryGB) GB of memory; this one has \(Int(gb.rounded())) GB. Kokoro runs well on it."
    }
    var downloadBytes: Int64 { parts.reduce(0) { $0 + $1.bytes } }
}

nonisolated enum LocalModelCatalog {
    /// sherpa-onnx: the open-source engine (Apache-2.0) that runs Kokoro. Pinned: the app's
    /// struct layouts (CSherpaOnnx) match exactly this version.
    static let sherpa = LocalModel.Part(
        name: "Speech engine",
        source: .archive(url: URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/v1.13.8/sherpa-onnx-v1.13.8-osx-arm64-shared-lib.tar.bz2")!,
                         sha256: "ae77050cdae565496059d96f5ab33d77b397a0864282a4e4a26e3b3b3effb948",
                         root: "sherpa-onnx-v1.13.8-osx-arm64-shared-lib/lib"),
        bytes: 8_773_198,
        folder: "sherpa-onnx-1.13.8",
        required: ["libsherpa-onnx-c-api.dylib", "libonnxruntime.dylib"])

    static let kokoroVoices = LocalModel.Part(
        name: "Kokoro v1.0 voices",
        source: .archive(url: URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-multi-lang-v1_0.tar.bz2")!,
                         sha256: "c5f7e2d2caf082bc1d20fb70334a61d99d20b484500aad32e7cf84c128ea3298",
                         root: "kokoro-multi-lang-v1_0"),
        bytes: 349_906_910,
        folder: "kokoro-v1.0",
        required: ["model.onnx", "voices.bin", "tokens.txt", "lexicon-us-en.txt", "espeak-ng-data/phontab"])

    static let kokoro = LocalModel(
        id: "kokoro-v1.0",
        providerID: KokoroProvider.providerID,
        origin: "Downloads from the sherpa-onnx project on GitHub, is checked, and is ready in a minute or two on a good connection.",
        name: "Kokoro",
        tagline: "Natural, expressive voices that run entirely on this Mac.",
        facts: [
            "28 English voices: 20 American, 8 British",
            "Free and private: nothing leaves your Mac",
            "Works offline once downloaded",
            "About 4× faster than real time on Apple silicon",
        ],
        credit: "Kokoro-82M by hexgrad (Apache-2.0), run with sherpa-onnx (Apache-2.0) and espeak-ng (GPL-3.0).",
        parts: [sherpa, kokoroVoices])

    /// uv (Astral, MIT/Apache-2.0): builds Breeze's private Python without touching the system's.
    static let uv = LocalModel.Part(
        name: "Setup tool",
        source: .archive(url: URL(string: "https://github.com/astral-sh/uv/releases/download/0.12.18/uv-aarch64-apple-darwin.tar.gz")!,
                         sha256: "cf40e0c6a202190ccd9e0406dcfdd5b2d6668a9a5c779b17948963df32aafe5b",
                         root: "uv-aarch64-apple-darwin"),
        bytes: 16_963_768,
        folder: "uv-0.12.18",
        required: ["uv"])

    /// MLX Audio and its dependencies, pinned to the versions tested with Breeze.
    static let breezeRuntime = LocalModel.Part(
        name: "Breeze speech engine",
        source: .python(version: "3.12.14", packages: [
            "annotated-doc==0.0.5", "anyio==4.15.1", "certifi==2026.7.22", "cffi==2.1.1", "click==8.5.0", "filelock==4.0.3",
            "fsspec==2026.9.0", "h11==0.16.0", "hf-xet==1.6.0", "httpcore==1.0.9", "httpx==0.28.1", "huggingface-hub==1.33.0",
            "idna==3.20", "markdown-it-py==4.2.0", "mdurl==0.1.2", "miniaudio==1.71", "mlx==0.32.2", "mlx-audio==0.5.5",
            "mlx-metal==0.32.2", "numpy==2.5.3", "packaging==26.3", "pycparser==3.0", "pygments==2.21.0", "pyyaml==6.0.3",
            "regex==2026.9.10", "rich==15.0.0", "safetensors==0.8.0", "scipy==1.18.1", "shellingham==1.5.4",
            "sounddevice==0.5.6", "tokenizers==0.23.2", "tqdm==4.70.1", "transformers==5.17.0", "typer==0.27.2",
            "typing-extensions==4.16.0",
        ], uvPart: "uv-0.12.18"),
        bytes: 120_000_000, // roughly what's fetched; the installed size is larger
        folder: "breeze-runtime-1",
        required: ["env/bin/python", ".ready"])

    static let breezeWeights = LocalModel.Part(
        name: "Breeze TTS 2 model",
        source: .files(base: URL(string: "https://huggingface.co/mlx-community/Breeze-TTS-2-mlx-8bit/resolve/c6e4a2ff6ab9afba68b7853de802273ffe23fb49")!, files: [
            .init(path: "LICENSE", bytes: 18_856),
            .init(path: "NOTICE", bytes: 146),
            .init(path: "README.md", bytes: 863),
            .init(path: "config.json", bytes: 12_379),
            .init(path: "generation_config.json", bytes: 251),
            .init(path: "model.safetensors.index.json", bytes: 98_863),
            .init(path: "special_tokens_map.json", bytes: 886),
            .init(path: "tokenizer_config.json", bytes: 1_157_960),
            .init(path: "tokenizer.json", bytes: 33_386_945, sha256: "d3ec9ac3eb2392389b9f5112e85d8b43316494addb587ba7b7a9d61eac23af96"),
            .init(path: "audio_tokenizer/config.json", bytes: 2_336),
            .init(path: "audio_tokenizer/configuration.json", bytes: 76),
            .init(path: "audio_tokenizer/preprocessor_config.json", bytes: 234),
            .init(path: "audio_tokenizer/model.safetensors", bytes: 682_293_092, sha256: "836b7b357f5ea43e889936a3709af68dfe3751881acefe4ecf0dbd30ba571258"),
            .init(path: "model.safetensors", bytes: 3_885_721_536, sha256: "d7a82315bcc59c3057f13bb85100743c7cd40692e38145fb255d6c1f0bf447bc"),
        ]),
        bytes: 4_602_694_423,
        folder: "breeze-tts-2-8bit",
        required: ["config.json", "model.safetensors", "audio_tokenizer/model.safetensors", "tokenizer.json"])

    static let breeze = LocalModel(
        id: "breeze-tts-2",
        providerID: BreezeProvider.providerID,
        symbol: "theatermasks.fill",
        colors: (3, 6),
        origin: "Downloads the model from Hugging Face and sets up its own private copy of Python on this Mac (your system is left alone). Every file is checked; allow five minutes or so on a good connection.",
        name: "Breeze TTS 2",
        tagline: "The most natural open voice model: each character's voice is designed from their casting note.",
        facts: [
            "Top-rated open voice model in blind listening tests",
            "Voices designed from a description, like “a nervous 8-year-old boy”",
            "Acts out directions such as (laughing) or (whispering)",
            "Private and offline once downloaded",
        ],
        credit: "Breeze TTS 2 by BreezeBlue (RESONIA, Inc.), 8-bit MLX conversion by mlx-community, run with MLX Audio (MIT) and MLX (MIT).",
        parts: [uv, breezeRuntime, breezeWeights],
        license: .init(name: "BreezeBlue Research and Non-Commercial License",
                       url: URL(string: "https://huggingface.co/BreezeBlue/Breeze-TTS-2/blob/main/LICENSE")!,
                       summary: "Free for personal, educational and research use. Not for commercial use, including anything you sell or are paid for."),
        note: "Slow: about 8–12 seconds a line (and ~10 GB of memory while working), so a short play takes under an hour and a full-length one several hours. Render ahead with Prepare Audio, overnight if need be; lines already made are kept.",
        minimumMemoryGB: 16)

    static let all = [breeze, kokoro]

    /// `LL_MODELS_DIR` points tests at a scratch folder, so they never touch the user's models.
    static let directory: URL = ProcessInfo.processInfo.environment["LL_MODELS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LineLearner/Models", isDirectory: true)

    static func folder(_ part: LocalModel.Part) -> URL { directory.appendingPathComponent(part.folder, isDirectory: true) }
    static func folder(named name: String) -> URL { directory.appendingPathComponent(name, isDirectory: true) }

    static func isInstalled(_ part: LocalModel.Part) -> Bool {
        let folder = folder(part)
        return part.required.allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    static func isInstalled(_ model: LocalModel) -> Bool { model.parts.allSatisfy(isInstalled) }
}

/// Downloads, installs and removes local models, with progress for the interface.
@Observable
final class LocalModels {
    enum State: Equatable {
        case notInstalled
        case downloading(part: String, done: Int64, total: Int64, bytesPerSecond: Double)
        case installing(part: String)
        case installed(bytes: Int64)
        case failed(String)
    }

    private(set) var states: [String: State] = [:]
    /// Bumped on install or removal, so voice lists reload.
    private(set) var version = 0
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var downloaders: [String: Downloader] = [:]
    @ObservationIgnored private var processes: [String: Process] = [:]
    /// Called after a model is installed or removed (the app reloads its voice lists).
    @ObservationIgnored var onChange: (() -> Void)?

    init() {
        for model in LocalModelCatalog.all { refresh(model) }
    }

    func state(_ model: LocalModel) -> State { states[model.id] ?? .notInstalled }

    /// Off-screen snapshots only: show a state without downloading anything.
    func show(_ state: State, for model: LocalModel) { states[model.id] = state }

    /// Observable: views reading this redraw when the model is installed or removed.
    func isInstalled(_ model: LocalModel) -> Bool {
        if case .installed = state(model) { return true }
        return false
    }

    // MARK: Licence

    /// Kept as a file in the models folder (so tests pointed at a scratch folder never touch the
    /// user's choice), and kept when the model is deleted.
    private func acceptanceFile(_ model: LocalModel) -> URL {
        LocalModelCatalog.directory.appendingPathComponent(".accepted-license-\(model.id)")
    }

    func hasAcceptedLicense(_ model: LocalModel) -> Bool {
        _ = version
        return model.license == nil || FileManager.default.fileExists(atPath: acceptanceFile(model).path)
    }

    func acceptLicense(_ model: LocalModel, _ accepted: Bool) {
        if accepted {
            try? FileManager.default.createDirectory(at: LocalModelCatalog.directory, withIntermediateDirectories: true)
            FileManager.default.createFile(atPath: acceptanceFile(model).path, contents: Data(Date().ISO8601Format().utf8))
        } else {
            try? FileManager.default.removeItem(at: acceptanceFile(model))
        }
        version += 1
    }

    // MARK: Install

    func refresh(_ model: LocalModel) {
        guard tasks[model.id] == nil else { return }
        states[model.id] = LocalModelCatalog.isInstalled(model) ? .installed(bytes: diskBytes(model)) : .notInstalled
    }

    func install(_ model: LocalModel) {
        guard tasks[model.id] == nil, hasAcceptedLicense(model), model.unsupportedReason == nil else { return }
        let needed = model.parts.filter { !LocalModelCatalog.isInstalled($0) }
        // Room for the download and what it becomes, with a margin.
        try? FileManager.default.createDirectory(at: LocalModelCatalog.directory, withIntermediateDirectories: true)
        let space = (try? LocalModelCatalog.directory
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage) ?? .max
        let wanted = needed.reduce(Int64(0)) { total, part in
            switch part.source {
            case .archive: total + part.bytes * 2
            case .files: total + part.bytes
            case .python: total + 1_500_000_000
            }
        } + 500_000_000
        guard space >= wanted else {
            states[model.id] = .failed("Not enough free space: \(fileSize(wanted)) needed.")
            return
        }
        tasks[model.id] = Task {
            defer { tasks[model.id] = nil; downloaders[model.id] = nil; processes[model.id] = nil }
            do {
                for part in needed where !LocalModelCatalog.isInstalled(part) {
                    try await installPart(part, for: model)
                }
                states[model.id] = .installed(bytes: diskBytes(model))
                version += 1
                onChange?()
            } catch is CancellationError {
                states[model.id] = .notInstalled
            } catch let error as URLError where error.code == .cancelled {
                states[model.id] = .notInstalled
            } catch {
                states[model.id] = Task.isCancelled ? .notInstalled : .failed(error.localizedDescription)
            }
        }
    }

    func cancel(_ model: LocalModel) {
        downloaders[model.id]?.cancel()
        processes[model.id]?.terminate()
        tasks[model.id]?.cancel()
    }

    /// Removes a model. Shared parts (an engine another installed model uses) stay.
    func delete(_ model: LocalModel) async {
        cancel(model)
        if model.id == LocalModelCatalog.kokoro.id { await KokoroEngine.shared.unload() }
        if model.id == LocalModelCatalog.breeze.id { await BreezeEngine.shared.stop() }
        let others = LocalModelCatalog.all.filter { $0.id != model.id && LocalModelCatalog.isInstalled($0) }
        let keep = Set(others.flatMap { $0.parts.map(\.folder) })
        for part in model.parts where !keep.contains(part.folder) {
            try? FileManager.default.removeItem(at: LocalModelCatalog.folder(part))
        }
        if model.id == LocalModelCatalog.breeze.id { try? FileManager.default.removeItem(at: BreezeProvider.voicesDirectory) }
        states[model.id] = .notInstalled
        version += 1
        onChange?()
    }

    private func installPart(_ part: LocalModel.Part, for model: LocalModel) async throws {
        try FileManager.default.createDirectory(at: LocalModelCatalog.directory, withIntermediateDirectories: true)
        let work = LocalModelCatalog.directory.appendingPathComponent(".download-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let target = LocalModelCatalog.folder(part)

        switch part.source {
        case let .archive(url, sha256, root):
            let archive = work.appendingPathComponent("archive")
            try await download(url, to: archive, part: part, model: model, done: 0)
            states[model.id] = .installing(part: part.name)
            try await verify(archive, sha256: sha256, part: part)
            let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
            try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
            try await Task.detached { try Self.run("/usr/bin/tar", ["-xf", archive.path, "-C", unpacked.path]) }.value
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: unpacked.appendingPathComponent(root, isDirectory: true), to: target)

        case let .files(base, files):
            let staging = work.appendingPathComponent("files", isDirectory: true)
            var done: Int64 = 0
            // Small files first, so a failure shows up before the long downloads.
            for file in files.sorted(by: { $0.bytes < $1.bytes }) {
                try Task.checkCancellation()
                let destination = staging.appendingPathComponent(file.path)
                try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                try await download(base.appendingPathComponent(file.path), to: destination, part: part, model: model, done: done)
                let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? -1
                guard size == file.bytes else { throw Self.damaged(part) }
                if let sha256 = file.sha256 {
                    states[model.id] = .installing(part: part.name)
                    try await verify(destination, sha256: sha256, part: part)
                }
                done += file.bytes
            }
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.moveItem(at: staging, to: target)

        case let .python(version, packages, uvFolder):
            // Built in place: a Python environment records its own location, so it can't be moved.
            states[model.id] = .installing(part: part.name)
            try? FileManager.default.removeItem(at: target)
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
            do {
                let uv = LocalModelCatalog.folder(named: uvFolder).appendingPathComponent("uv").path
                let environment = [
                    "UV_PYTHON_INSTALL_DIR": target.appendingPathComponent("python").path,
                    "UV_CACHE_DIR": work.appendingPathComponent("cache").path,
                    "UV_NO_CONFIG": "1", "HOME": work.path,
                ]
                let env = target.appendingPathComponent("env").path
                try await runTracked(uv, ["venv", "--python", version, "--managed-python", env], environment: environment, model: model)
                let requirements = work.appendingPathComponent("requirements.txt")
                try packages.joined(separator: "\n").write(to: requirements, atomically: true, encoding: .utf8)
                try await runTracked(uv, ["pip", "install", "--python", "\(env)/bin/python", "--no-deps", "-r", requirements.path],
                                     environment: environment, model: model)
                // Prove it imports before calling it installed.
                try await runTracked("\(env)/bin/python", ["-c", "import mlx_audio.tts, scipy.io.wavfile"], environment: [:], model: model)
                FileManager.default.createFile(atPath: target.appendingPathComponent(".ready").path, contents: Data())
            } catch {
                try? FileManager.default.removeItem(at: target)
                throw error
            }
        }
        guard LocalModelCatalog.isInstalled(part) else {
            throw NSError(domain: "LineLearner", code: 3, userInfo: [NSLocalizedDescriptionKey: "\(part.name) is missing files after installing."])
        }
    }

    /// Downloads one file, reporting progress for the whole part (`done` bytes already fetched).
    private func download(_ url: URL, to destination: URL, part: LocalModel.Part, model: LocalModel, done: Int64) async throws {
        let downloader = Downloader()
        downloaders[model.id] = downloader
        let started = Date()
        if case .downloading = states[model.id] {} else {
            states[model.id] = .downloading(part: part.name, done: done, total: part.bytes, bytesPerSecond: 0)
        }
        try await downloader.download(url, to: destination) { [weak self] written, _ in
            Task { @MainActor in
                guard let self else { return }
                let previous: Double = if case let .downloading(_, _, _, rate) = self.states[model.id] { rate } else { 0 }
                let elapsed = Date().timeIntervalSince(started)
                // Keep the part's speed steady across its files.
                let rate = elapsed > 1 ? Double(written) / elapsed : previous
                self.states[model.id] = .downloading(part: part.name, done: done + written, total: part.bytes, bytesPerSecond: rate)
            }
        }
        try Task.checkCancellation()
    }

    private func verify(_ file: URL, sha256: String, part: LocalModel.Part) async throws {
        let digest = try await Task.detached { try Self.sha256(of: file) }.value
        guard digest == sha256 else { throw Self.damaged(part) }
    }

    /// Runs a setup step as a child process that Cancel can stop.
    private func runTracked(_ executable: String, _ arguments: [String], environment: [String: String], model: LocalModel) async throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        if !environment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        }
        let errors = Pipe()
        process.standardError = errors
        process.standardOutput = FileHandle.nullDevice
        processes[model.id] = process
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            process.terminationHandler = { process in
                let message = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                if process.terminationStatus == 0 {
                    continuation.resume()
                } else {
                    let tail = message.split(separator: "\n").suffix(3).joined(separator: " ")
                    continuation.resume(throwing: NSError(domain: "LineLearner", code: Int(process.terminationStatus),
                                                          userInfo: [NSLocalizedDescriptionKey: "Setting up the speech engine failed. \(tail)"]))
                }
            }
            do { try process.run() } catch { continuation.resume(throwing: error) }
        }
        processes[model.id] = nil
        try Task.checkCancellation()
    }

    /// `--downloadtest`: one download through the same retry-and-resume path installs use.
    static func testDownload(_ url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        try await Downloader().download(url, to: destination, progress: progress)
    }

    private static func damaged(_ part: LocalModel.Part) -> Error {
        NSError(domain: "LineLearner", code: 2, userInfo: [NSLocalizedDescriptionKey: "The download of \(part.name) was damaged. Please try again."])
    }

    private func diskBytes(_ model: LocalModel) -> Int64 {
        model.parts.reduce(0) { total, part in
            let folder = LocalModelCatalog.folder(part)
            let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey])
            var bytes: Int64 = 0
            while let url = files?.nextObject() as? URL {
                bytes += Int64((try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey]).totalFileAllocatedSize) ?? 0)
            }
            return total + bytes
        }
    }

    nonisolated private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().hexString
    }

    nonisolated private static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let errors = Pipe()
        process.standardError = errors
        // A termination handler rather than `waitUntilExit()`, which can miss an exit that already
        // happened; the error output is drained meanwhile so a chatty tool can't fill the pipe and stall.
        let exited = DispatchSemaphore(value: 0)
        process.terminationHandler = { @Sendable _ in exited.signal() }
        try process.run()
        let output = errors.fileHandleForReading.readDataToEndOfFile()
        exited.wait()
        guard process.terminationStatus == 0 else {
            let message = String(data: output, encoding: .utf8) ?? ""
            throw NSError(domain: "LineLearner", code: 4, userInfo: [NSLocalizedDescriptionKey: "Couldn't unpack the download. \(message)"])
        }
    }
}

/// One URLSession download with progress callbacks and cancellation. A dropped or stalled
/// connection is retried (up to 6 attempts, waiting longer each time), picking up where it
/// stopped when the server allows, so a hiccup late in a 4 GB file doesn't start it over.
nonisolated private final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct Failure: Error { var error: Error; var resumeData: Data? }

    private var continuation: CheckedContinuation<Void, Error>?
    private var destination: URL?
    private var progress: (@Sendable (Int64, Int64) -> Void)?
    private var session: URLSession?
    private var cancelled = false
    private let lock = NSLock()

    func download(_ url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        try await withTaskCancellationHandler {
            var resumeData: Data?
            var attempt = 0
            while true {
                do {
                    try await attemptDownload(url, resumeData: resumeData, to: destination, progress: progress)
                    return
                } catch let failure as Failure {
                    attempt += 1
                    guard !lock.withLock({ cancelled }), attempt < 6, Self.isTransient(failure.error) else { throw failure.error }
                    resumeData = failure.resumeData ?? resumeData
                    try await Task.sleep(for: .seconds(min(30, 1 << attempt)))
                }
            }
        } onCancel: {
            cancel()
        }
    }

    private func attemptDownload(_ url: URL, resumeData: Data?, to destination: URL,
                                 progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let configuration = URLSessionConfiguration.default
            // Hugging Face's CDN can go quiet for over a minute before the first byte of a
            // multi-gigabyte file; give up on a connection only after five silent minutes.
            configuration.timeoutIntervalForRequest = 300
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            let stop = lock.withLock { () -> Bool in
                self.continuation = continuation
                self.destination = destination
                self.progress = progress
                self.session = session
                return cancelled
            }
            if stop { finish(.failure(URLError(.cancelled))); return }
            let task = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
            task.resume()
        }
    }

    /// Worth trying again: the network, not the file.
    private static func isTransient(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost, .cannotFindHost,
                .dnsLookupFailed, .resourceUnavailable, .internationalRoamingOff, .dataNotAllowed, .secureConnectionFailed,
                .backgroundSessionWasDisconnected].contains(error.code)
    }

    func cancel() {
        let session = lock.withLock { () -> URLSession? in
            cancelled = true
            return self.session
        }
        session?.invalidateAndCancel()
    }

    private func finish(_ result: Result<Void, Error>) {
        let (continuation, session) = lock.withLock { () -> (CheckedContinuation<Void, Error>?, URLSession?) in
            defer { self.continuation = nil; self.session = nil }
            return (self.continuation, self.session)
        }
        continuation?.resume(with: result)
        session?.finishTasksAndInvalidate()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        lock.withLock { progress }?(totalBytesWritten, totalBytesExpectedToWrite)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // The file is deleted when this returns: move it now.
        guard let destination = lock.withLock({ self.destination }) else { return }
        if let http = downloadTask.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let error: Error = http.statusCode >= 500 ? URLError(.resourceUnavailable)
                : NSError(domain: "LineLearner", code: http.statusCode, userInfo: [NSLocalizedDescriptionKey: "The download server answered \(http.statusCode)."])
            finish(.failure(Failure(error: error, resumeData: nil)))
            return
        }
        do {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: location, to: destination)
            finish(.success(()))
        } catch {
            finish(.failure(Failure(error: error, resumeData: nil)))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        let resumeData = (error as NSError).userInfo[NSURLSessionDownloadTaskResumeData] as? Data
        finish(.failure(Failure(error: error, resumeData: resumeData)))
    }
}
