import AVFoundation
import Foundation
import LineLearnerCore

#if !APP_STORE
/// Siri's own voices — the six American voices (and British, Irish, Australian, South African ones)
/// you pick for Siri in System Settings.
///
/// macOS only exposes one of them (Aaron) to the public speech APIs, and only once it's downloaded
/// again for Spoken Content. The rest are reachable through Siri's speech service, the private
/// `SiriTTSService` framework, which renders them entirely on device from the voices Siri already
/// has downloaded. It's private API: everything here is looked up at runtime and fails soft, so if a
/// macOS update changes it, these voices simply disappear from the list and the others carry on.
nonisolated enum SiriAssistantVoices {
    /// Voice IDs look like `siri:en-US:nora:7` (language, name, engine generation).
    static let idPrefix = "siri:"

    static func isSiriAssistantVoice(_ id: String) -> Bool { id.hasPrefix(idPrefix) }

    private static let framework = "/System/Library/PrivateFrameworks/SiriTTSService.framework/Versions/A/SiriTTSService"
    private static let loaded: Bool = dlopen(framework, RTLD_NOW) != nil
        && NSClassFromString("SiriTTSDaemonSession") != nil
        && NSClassFromString("SiriTTSSynthesisRequest") != nil

    static var isAvailable: Bool { loaded }

    // MARK: Voices

    struct Voice: Sendable, Hashable {
        var language: String
        var name: String
        var type: Int
        var gender: Int

        /// Siri's expressive voices (macOS 27, on Macs with M3 or later and 12 GB of memory): a
        /// generation built on Apple's on-device language model ("fmvoice", type 7), and far more
        /// natural than the voices before.
        var isExpressive: Bool { type >= 7 }
    }

    /// This Mac has Siri's expressive voices downloaded.
    static func hasExpressiveVoices() async -> Bool {
        await downloaded().contains { $0.isExpressive && $0.language.hasPrefix("en") }
    }

    /// Downloaded Siri voices, newest engine generation of each, English (or the user's language).
    static func voices() async -> [VoiceInfo] {
        let language = Locale.current.language.languageCode?.identifier ?? "en"
        var best: [String: Voice] = [:]
        for v in await downloaded() where v.language.hasPrefix(language) || v.language.hasPrefix("en") {
            let key = "\(v.language)|\(v.name.lowercased())"
            if (best[key]?.type ?? -1) < v.type { best[key] = v }
        }
        return best.values
            // "Workout" voices are Siri's fitness-coach style, not for dialogue.
            .filter { !$0.name.lowercased().contains("workout") }
            .sorted { ($0.language, $0.name.lowercased()) < ($1.language, $1.name.lowercased()) }
            .map(info)
    }

    static func info(_ v: Voice) -> VoiceInfo {
        let region = Locale.current.localizedString(forIdentifier: v.language) ?? v.language
        return VoiceInfo(
            id: "\(idPrefix)\(v.language):\(v.name):\(v.type)",
            name: "Siri · \(displayName(v))",
            gender: v.gender == 1 ? .male : v.gender == 2 ? .female : .unknown,
            locale: v.language,
            // Above Apple's Premium voices, so casting reaches for them first; the expressive
            // generation above the rest.
            quality: v.isExpressive ? 7 : 6,
            detail: region + (v.isExpressive ? " · Expressive" : "") + (v.gender == 3 ? " · Gender-neutral" : "")
        )
    }

    /// "nora" → "Nora"; unnamed variants like "en-GB-C" → "British Voice C".
    static func displayName(_ v: Voice) -> String {
        if let m = v.name.wholeMatch(of: #/[a-z]{2}-([A-Z]{2})-([A-Z])/#) {
            let accent = ["US": "American", "GB": "British", "AU": "Australian", "IE": "Irish", "ZA": "South African", "IN": "Indian"][String(m.1)] ?? String(m.1)
            return "\(accent) Voice \(m.2)"
        }
        return v.name.prefix(1).uppercased() + v.name.dropFirst()
    }

    private static let cache = VoiceCache()

    private actor VoiceCache {
        var voices: [Voice]?
        func get() -> [Voice]? { voices }
        func set(_ v: [Voice]) { voices = v }
    }

    static func downloaded(refresh: Bool = false) async -> [Voice] {
        guard loaded else { return [] }
        if !refresh, let cached = await cache.get() { return cached }
        let objects = await downloadedObjects()
        let voices = objects.compactMap { o -> Voice? in
            guard let language = o.siriValue("language") as? String, let name = o.siriValue("name") as? String else { return nil }
            return Voice(language: language, name: name, type: (o.siriValue("type") as? Int) ?? 0, gender: (o.siriValue("gender") as? Int) ?? 0)
        }
        await cache.set(voices)
        return voices
    }

    private static func downloadedObjects() async -> [NSObject] {
        guard let session = makeSession() else { return [] }
        let result: [NSObject] = await withCheckedContinuation { (continuation: CheckedContinuation<Handoff<[NSObject]>, Never>) in
            let once = Once<[NSObject]>(continuation)
            let reply = listReply(once)
            let sel = NSSelectorFromString("downloadedVoicesMatching:reply:")
            guard session.responds(to: sel), let imp = session.method(for: sel) else { once.resume([]); return }
            typealias Fn = @convention(c) (NSObject, Selector, AnyObject?, AnyObject) -> Void
            unsafeBitCast(imp, to: Fn.self)(session, sel, nil, reply as AnyObject)
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) { once.resume([]) }
        }.value
        withExtendedLifetime(session) {}
        return result
    }

    // MARK: Rendering

    enum RenderError: LocalizedError {
        case unavailable, voiceMissing(String), failed(String), noAudio
        var errorDescription: String? {
            switch self {
            case .unavailable: "Siri voices aren't available on this version of macOS. Choose another voice."
            case .voiceMissing(let n): "The Siri voice “\(n)” isn't downloaded on this Mac. Choose it for Siri in System Settings → Siri to download it, or pick another voice."
            case .failed(let why): "Siri couldn't speak this line: \(why)"
            case .noAudio: "Siri returned no audio for this line."
            }
        }
    }

    /// Renders one line with a Siri voice into a CAF file (48 kHz mono), applying pitch and speed.
    static func render(_ request: SpeechRequest, to url: URL) async throws {
        guard loaded else { throw RenderError.unavailable }
        let parts = request.voice.voiceID.dropFirst(idPrefix.count).split(separator: ":").map(String.init)
        guard parts.count >= 2 else { throw RenderError.voiceMissing(request.voice.displayName) }
        let (language, name) = (parts[0], parts[1])
        let type = parts.count > 2 ? Int(parts[2]) : nil
        let objects = await downloadedObjects()
        let matches = objects.filter { ($0.siriValue("language") as? String) == language && ($0.siriValue("name") as? String)?.lowercased() == name.lowercased() }
        guard let voice = matches.first(where: { type == nil || ($0.siriValue("type") as? Int) == type }) ?? matches.first else {
            throw RenderError.voiceMissing(request.voice.displayName)
        }

        // Siri speeds up natively (cleanest); its pitch setting has no effect, so pitch is shifted after.
        let chunks = try await synthesize(request.text, voice: voice, rate: request.voice.rate)
        let temp = url.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".caf")
        defer { try? FileManager.default.removeItem(at: temp) }
        try decode(chunks, to: temp)
        try await AudioEffects.convert(temp, to: url, pitch: request.voice.pitch, rate: 1)
    }

    struct Chunk: @unchecked Sendable {
        var asbd: AudioStreamBasicDescription
        var data: Data
        var packetDescriptions: Data
        var packetCount: Int
    }

    private static func synthesize(_ text: String, voice: NSObject, rate: Double) async throws -> [Chunk] {
        guard let session = makeSession(), let requestClass = NSClassFromString("SiriTTSSynthesisRequest") as? NSObject.Type else { throw RenderError.unavailable }
        let initSel = NSSelectorFromString("initWithText:voice:")
        // Private API: check every method exists before calling it (a missing one would crash, not fail).
        guard requestClass.instancesRespond(to: initSel), requestClass.instancesRespond(to: NSSelectorFromString("setDidGenerateAudio:")),
              session.responds(to: NSSelectorFromString("synthesizeWithRequest:didFinish:")) else { throw RenderError.unavailable }
        guard let alloc = requestClass.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue(),
              let initIMP = requestClass.instanceMethod(for: initSel) else { throw RenderError.unavailable }
        typealias InitFn = @convention(c) (AnyObject, Selector, NSString, AnyObject) -> AnyObject?
        guard let request = unsafeBitCast(initIMP, to: InitFn.self)(alloc, initSel, text as NSString, voice) as? NSObject else { throw RenderError.unavailable }

        if abs(rate - 1) > 0.01, request.responds(to: NSSelectorFromString("setRate:")) {
            request.setValue(min(2, max(0.5, rate)), forKey: "rate")
        }
        let collector = ChunkCollector()
        request.setValue(audioHandler(collector), forKey: "didGenerateAudio")
        let error: String? = await withCheckedContinuation { (continuation: CheckedContinuation<Handoff<String?>, Never>) in
            let once = Once<String?>(continuation)
            let sel = NSSelectorFromString("synthesizeWithRequest:didFinish:")
            guard session.responds(to: sel), let imp = session.method(for: sel) else { once.resume("unsupported"); return }
            typealias Fn = @convention(c) (NSObject, Selector, AnyObject, AnyObject) -> Void
            unsafeBitCast(imp, to: Fn.self)(session, sel, request, finishHandler(once) as AnyObject)
            DispatchQueue.global().asyncAfter(deadline: .now() + 60) { once.resume("timed out") }
        }.value
        withExtendedLifetime((session, request)) {}
        if let error { throw RenderError.failed(error) }
        let chunks = collector.chunks
        guard !chunks.isEmpty else { throw RenderError.noAudio }
        return chunks
    }

    /// Siri streams Opus packets (or occasionally PCM); decode them to one PCM file.
    static func decode(_ chunks: [Chunk], to url: URL) throws {
        guard var asbd = chunks.first?.asbd, let input = AVAudioFormat(streamDescription: &asbd) else { throw RenderError.noAudio }
        let output = AVAudioFormat(standardFormatWithSampleRate: asbd.mSampleRate, channels: 1)!
        let file = try AVAudioFile(forWriting: url, settings: output.settings, commonFormat: .pcmFormatFloat32, interleaved: false)

        if asbd.mFormatID == kAudioFormatLinearPCM {
            let pcm = chunks.reduce(into: Data()) { $0.append($1.data) }
            let frames = AVAudioFrameCount(pcm.count / max(1, Int(asbd.mBytesPerFrame)))
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input, frameCapacity: frames), let converter = AVAudioConverter(from: input, to: output),
                  let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: frames) else { throw RenderError.noAudio }
            buffer.frameLength = frames
            // Copy whole frames only: a trailing partial frame would overrun the buffer.
            let bytes = Int(frames) * max(1, Int(asbd.mBytesPerFrame))
            pcm.withUnsafeBytes { _ = memcpy(buffer.audioBufferList.pointee.mBuffers.mData, $0.baseAddress, bytes) }
            try converter.convert(to: out, from: buffer)
            try file.write(from: out)
            return
        }

        guard let converter = AVAudioConverter(from: input, to: output) else { throw RenderError.noAudio }
        let feeder = PacketFeeder(chunks: chunks, format: input)
        while true {
            guard let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(asbd.mSampleRate)) else { break }
            var error: NSError?
            let status = converter.convert(to: out, error: &error) { _, status in feeder.next(status) }
            if let error { throw error }
            if out.frameLength > 0 { try file.write(from: out) }
            if status == .endOfStream || status == .error || (status == .inputRanDry && feeder.isEmpty) { break }
        }
    }

    // MARK: Runtime plumbing (callbacks arrive on the service's own queues)

    private static func makeSession() -> NSObject? {
        guard loaded, let cls = NSClassFromString("SiriTTSDaemonSession") as? NSObject.Type else { return nil }
        return cls.init()
    }

    private static func listReply(_ once: Once<[NSObject]>) -> @convention(block) (AnyObject?) -> Void {
        { result in once.resume((result as? [NSObject]) ?? []) }
    }

    private static func finishHandler(_ once: Once<String?>) -> @convention(block) (AnyObject?) -> Void {
        { error in once.resume(error.map { ($0 as? NSError)?.localizedDescription ?? "\($0)" }) }
    }

    private static func audioHandler(_ collector: ChunkCollector) -> @convention(block) (AnyObject?) -> Void {
        { audio in
            guard let audio = audio as? NSObject, let data = audio.siriValue("audioData") as? Data else { return }
            var asbd = AudioStreamBasicDescription()
            (audio.siriValue("asbd") as? NSValue)?.getValue(&asbd, size: MemoryLayout<AudioStreamBasicDescription>.size)
            collector.add(Chunk(asbd: asbd, data: data,
                                packetDescriptions: (audio.siriValue("packetDescriptions") as? Data) ?? Data(),
                                packetCount: (audio.siriValue("packetCount") as? Int) ?? 0))
        }
    }

    private final class ChunkCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [Chunk] = []
        func add(_ c: Chunk) { lock.lock(); items.append(c); lock.unlock() }
        var chunks: [Chunk] { lock.lock(); defer { lock.unlock() }; return items }
    }

    /// The service's objects aren't Sendable, but each is handed over exactly once.
    private struct Handoff<T>: @unchecked Sendable { let value: T }

    private final class Once<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Handoff<T>, Never>?
        init(_ c: CheckedContinuation<Handoff<T>, Never>) { continuation = c }
        func resume(_ value: T) {
            lock.lock(); let c = continuation; continuation = nil; lock.unlock()
            c?.resume(returning: Handoff(value: value))
        }
    }

    /// Hands Opus packets to `AVAudioConverter` one chunk at a time.
    private final class PacketFeeder: @unchecked Sendable {
        private var chunks: [Chunk]
        private let format: AVAudioFormat
        init(chunks: [Chunk], format: AVAudioFormat) { self.chunks = chunks.filter { $0.packetCount > 0 }; self.format = format }
        var isEmpty: Bool { chunks.isEmpty }

        func next(_ status: UnsafeMutablePointer<AVAudioConverterInputStatus>) -> AVAudioBuffer? {
            guard !chunks.isEmpty else { status.pointee = .endOfStream; return nil }
            let chunk = chunks.removeFirst()
            let buffer = AVAudioCompressedBuffer(format: format, packetCapacity: AVAudioPacketCount(chunk.packetCount), maximumPacketSize: max(1, chunk.data.count))
            chunk.data.withUnsafeBytes { _ = memcpy(buffer.data, $0.baseAddress, chunk.data.count) }
            if let descriptions = buffer.packetDescriptions {
                let size = min(chunk.packetDescriptions.count, chunk.packetCount * MemoryLayout<AudioStreamPacketDescription>.size)
                chunk.packetDescriptions.withUnsafeBytes { _ = memcpy(descriptions, $0.baseAddress, size) }
            }
            buffer.packetCount = AVAudioPacketCount(chunk.packetCount)
            buffer.byteLength = UInt32(chunk.data.count)
            status.pointee = .haveData
            return buffer
        }
    }
}

nonisolated private extension NSObject {
    /// Key-value lookup that returns nil for a property this object doesn't have, instead of
    /// raising (which would crash) — Siri's classes are private and can change with macOS.
    func siriValue(_ key: String) -> Any? {
        responds(to: NSSelectorFromString(key)) ? value(forKey: key) : nil
    }
}

#else
/// The Mac App Store build (`LL_APP_STORE=1`), where private API isn't allowed: Siri's own voices
/// aren't offered, and Apple's public voices are used instead. Same shape as the real one.
nonisolated enum SiriAssistantVoices {
    static let idPrefix = "siri:"

    static func isSiriAssistantVoice(_ id: String) -> Bool { id.hasPrefix(idPrefix) }

    static var isAvailable: Bool { false }
    static func hasExpressiveVoices() async -> Bool { false }

    struct Voice: Sendable, Hashable {
        var language: String
        var name: String
        var type: Int
        var gender: Int
    }

    static func voices() async -> [VoiceInfo] { [] }

    static func downloaded(refresh: Bool = false) async -> [Voice] { [] }

    enum RenderError: LocalizedError {
        case unavailable
        var errorDescription: String? { "Siri voices aren't available in this version of Greenroom. Choose another voice." }
    }

    static func render(_ request: SpeechRequest, to url: URL) async throws {
        throw RenderError.unavailable
    }
}
#endif
