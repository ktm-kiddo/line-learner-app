import AVFoundation
import Speech
import LineLearnerCore

/// Listens to a freshly rendered clip and says whether it can be the line it was asked for.
nonisolated enum ClipVerifier {
    /// What's wrong with the clip at `url` as a reading of `text`, if anything. Goes by how long
    /// the speech lasts and, where this Mac can transcribe `locale`, by how many words are heard.
    static func problem(with url: URL, text: String, locale: String?) async -> (problem: ClipCheck.Problem, severity: Double)? {
        // A clip that can't be measured isn't failed here: playing it will say what's wrong.
        guard let buffer = AudioEffects.read(url), buffer.format.sampleRate > 0 else { return nil }
        let rate = buffer.format.sampleRate
        let clip = Double(buffer.frameLength) / rate
        var peak: Float = 0
        if let data = buffer.floatChannelData?[0] { for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(data[i])) } }
        let bounds = AudioEffects.speechBounds(for: buffer)
        let speech = peak < 0.01 ? 0 : Double(bounds.count) / rate
        if let found = ClipCheck.problem(text: text, speechSeconds: speech, clipSeconds: clip) { return found }
        // An empty transcript of audible speech means the listening failed, not the voice.
        guard let locale, let heard = try? await Transcriber.transcribe(url, locale: locale), heard.contains(where: \.isLetter) else { return nil }
        return ClipCheck.problem(text: text, speechSeconds: speech, clipSeconds: clip, heardWords: ClipCheck.wordCount(heard))
    }
}

/// On-device transcription of an audio file (SpeechAnalyzer: no permission prompt needed for files).
nonisolated enum Transcriber {
    /// Throws when the language's model isn't on this Mac: nothing is downloaded for this.
    static func transcribe(_ url: URL, locale identifier: String = "en-US") async throws -> String {
        guard SpeechTranscriber.isAvailable, let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: identifier)),
              await SpeechTranscriber.installedLocales.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) else {
            throw CocoaError(.featureUnsupported)
        }
        let transcriber = SpeechTranscriber(locale: locale, preset: .transcription)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        let file = try AVAudioFile(forReading: url)
        async let text = transcriber.results.reduce("") { $0 + String($1.text.characters) }
        if let last = try await analyzer.analyzeSequence(from: file) {
            try await analyzer.finalizeAndFinish(through: last)
        } else {
            await analyzer.cancelAndFinishNow()
        }
        return try await text
    }
}
