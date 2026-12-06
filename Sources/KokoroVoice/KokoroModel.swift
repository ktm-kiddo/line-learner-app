import CryptoKit
import Foundation
import Observation

/// Kokoro's voices as downloaded: the model, its voice styles and pronunciation data. Data only;
/// the engine that runs them is part of the app.
public struct KokoroModel: Sendable, Equatable {
    /// Its folder in the models folder.
    public var folderName: String
    /// A .tar.bz2 from the sherpa-onnx project, checked against its SHA-256. (The project
    /// replaces these files in place now and then: on 26 Oct 2026 it did, which broke the earlier
    /// pin. GitHub lists each file's current digest in the release's assets.)
    public var archive: URL
    public var sha256: String
    /// Download size.
    public var bytes: Int64
    /// The folder inside the archive that becomes `folder`.
    var root: String
    var modelFile: String

    /// Full precision. Faster than the 8-bit one as well as better (on an M5 with two threads,
    /// as a phone runs it: 2.8× real time against 1.9×), for about 820 MB of memory while loaded.
    public static let standard = KokoroModel(
        folderName: "kokoro-v1.0",
        archive: URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-multi-lang-v1_0.tar.bz2")!,
        sha256: "60703707bc05ccd48d60e1eb723f38b07d6e474795a0b6a588d7220400e0f7a4",
        bytes: 349_886_476,
        root: "kokoro-multi-lang-v1_0",
        modelFile: "model.onnx")

    /// The same voices at 8 bits: under half the download and a quarter less memory (about 600 MB),
    /// for devices with little to spare.
    public static let compact = KokoroModel(
        folderName: "kokoro-v1.0-int8",
        archive: URL(string: "https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models/kokoro-int8-multi-lang-v1_0.tar.bz2")!,
        sha256: "72c347230107ef8a31098ec4d468a605244beef5f1ed00db97efa13518800653",
        bytes: 132_353_410,
        root: "kokoro-int8-multi-lang-v1_0",
        modelFile: "model.int8.onnx")

    /// `LL_MODELS_DIR` points tests at a scratch folder, so they never touch the user's models.
    public static let directory: URL = ProcessInfo.processInfo.environment["LL_MODELS_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("LineLearner/Models", isDirectory: true)

    public var folder: URL { Self.directory.appendingPathComponent(folderName, isDirectory: true) }

    public var isInstalled: Bool {
        [modelFile, "voices.bin", "tokens.txt", "lexicon-us-en.txt", "espeak-ng-data/phontab"]
            .allSatisfy { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) }
    }

    /// The one to download on this device: the full one, unless memory is short (under 6 GB).
    public static var recommended: KokoroModel {
        ProcessInfo.processInfo.physicalMemory < 5_500_000_000 ? compact : standard
    }

    /// The model on this device, the full one if both are.
    public static var installed: KokoroModel? { [standard, compact].first(where: \.isInstalled) }

    static func modelFile(in folder: URL) -> String {
        [standard, compact].first { $0.folderName == folder.lastPathComponent }?.modelFile ?? standard.modelFile
    }
}

/// Downloads, checks, unpacks and removes Kokoro's voices, with progress for the interface.
@MainActor
@Observable
public final class KokoroInstaller {
    public enum State: Equatable {
        case notInstalled
        case downloading(done: Int64, total: Int64)
        case installing
        case installed
        case failed(String)
    }

    public let model: KokoroModel
    public private(set) var state: State
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Called after the voices are installed or removed.
    @ObservationIgnored public var onChange: (() -> Void)?

    public init(model: KokoroModel) {
        self.model = model
        state = model.isInstalled ? .installed : .notInstalled
    }

    public var isInstalled: Bool { state == .installed }
    public var isWorking: Bool {
        switch state {
        case .downloading, .installing: true
        default: false
        }
    }

    public func refresh() {
        guard task == nil else { return }
        state = model.isInstalled ? .installed : .notInstalled
    }

    public func install() {
        guard task == nil, !model.isInstalled else { return }
        let model = model
        state = .downloading(done: 0, total: model.bytes)
        task = Task {
            defer { task = nil }
            let work = KokoroModel.directory.appendingPathComponent(".download-\(model.folderName)", isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
                Self.excludeFromBackup(KokoroModel.directory)
                // Room for the archive and what it unpacks to, with a margin.
                let space = (try? KokoroModel.directory.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                    .volumeAvailableCapacityForImportantUsage) ?? .max
                guard space >= model.bytes * 2 + 200_000_000 else {
                    throw Problem("Not enough free space: about \(ByteCountFormatter.string(fromByteCount: model.bytes * 2 + 200_000_000, countStyle: .file)) is needed.")
                }
                let archive = work.appendingPathComponent("archive.tar.bz2")
                try await Download().run(model.archive, to: archive) { [weak self] done, total in
                    Task { @MainActor in
                        guard let self, case .downloading = self.state else { return }
                        self.state = .downloading(done: done, total: total > 0 ? total : model.bytes)
                    }
                }
                try Task.checkCancellation()
                state = .installing
                try await Task.detached(priority: .userInitiated) {
                    guard try Self.sha256(of: archive) == model.sha256 else {
                        throw Problem("The download was damaged. Please try again.")
                    }
                    let unpacked = work.appendingPathComponent("unpacked", isDirectory: true)
                    try? FileManager.default.removeItem(at: unpacked)
                    try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
                    try Untar.extract(archive, root: model.root, to: unpacked)
                    try? FileManager.default.removeItem(at: model.folder)
                    try FileManager.default.moveItem(at: unpacked, to: model.folder)
                }.value
                try? FileManager.default.removeItem(at: work)
                guard model.isInstalled else { throw Problem("Kokoro's voices are missing files after installing. Please try again.") }
                state = .installed
                onChange?()
            } catch {
                // A cancelled download keeps what it fetched, to pick up from next time.
                let cancelled = Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled
                if !cancelled { try? FileManager.default.removeItem(at: work.appendingPathComponent("unpacked")) }
                state = cancelled ? .notInstalled : .failed(error.localizedDescription)
            }
        }
    }

    public func cancel() {
        task?.cancel()
    }

    public func delete() async {
        task?.cancel()
        await KokoroEngine.shared.unload()
        try? FileManager.default.removeItem(at: model.folder)
        try? FileManager.default.removeItem(at: KokoroModel.directory.appendingPathComponent(".download-\(model.folderName)"))
        state = .notInstalled
        onChange?()
    }

    private struct Problem: LocalizedError {
        var message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    /// It can be downloaded again, so it shouldn't fill the user's iCloud backup.
    nonisolated private static func excludeFromBackup(_ url: URL) {
        var url = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    nonisolated private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 8 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// One download with progress and cancellation. A dropped connection is retried (up to 6
/// attempts, waiting longer each time), picking up where it stopped when the server allows.
private final class Download: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct Failure: Error { var error: Error; var resumeData: Data? }

    private var continuation: CheckedContinuation<Void, Error>?
    private var destination: URL?
    private var progress: (@Sendable (Int64, Int64) -> Void)?
    private var session: URLSession?
    private var cancelled = false
    private let lock = NSLock()

    func run(_ url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64) -> Void) async throws {
        // What an interrupted download left behind, to carry on from.
        let partial = destination.appendingPathExtension("resume")
        var resumeData = try? Data(contentsOf: partial)
        try await withTaskCancellationHandler {
            var attempt = 0
            while true {
                do {
                    try await attemptDownload(url, resumeData: resumeData, to: destination, progress: progress)
                    try? FileManager.default.removeItem(at: partial)
                    return
                } catch let failure as Failure {
                    attempt += 1
                    resumeData = failure.resumeData
                    if let resumeData { try? resumeData.write(to: partial) } else { try? FileManager.default.removeItem(at: partial) }
                    guard !lock.withLock({ cancelled }), attempt < 6, Self.isTransient(failure.error) else { throw failure.error }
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
            configuration.timeoutIntervalForRequest = 120
            let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
            let stop = lock.withLock { () -> Bool in
                self.continuation = continuation
                self.destination = destination
                self.progress = progress
                self.session = session
                return cancelled
            }
            if stop { finish(.failure(Failure(error: URLError(.cancelled), resumeData: resumeData))); return }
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

    private func cancel() {
        let session = lock.withLock { () -> URLSession? in
            cancelled = true
            return self.session
        }
        // Cancelling this way hands back what was fetched (see didCompleteWithError).
        session?.getAllTasks { tasks in
            for case let task as URLSessionDownloadTask in tasks { task.cancel { _ in } }
        }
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
