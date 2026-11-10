import Foundation
import FoundationModels
import LineLearnerCore

/// Anything that can turn (system, user) into text. Implementations are free of UI state.
nonisolated protocol LLMClient: Sendable {
    var name: String { get }
    /// Lines per request that comfortably fit the model's context.
    var preferredChunkLines: Int { get }
    func complete(system: String, user: String) async throws -> String
}

nonisolated enum LLMError: LocalizedError {
    case missingKey(String)
    case unavailable(String)
    case http(Int, String)
    /// The request didn't fit the model's context window.
    case tooLong
    /// The model's safety system declined this passage.
    case refused

    var errorDescription: String? {
        switch self {
        case .missingKey(let service): "Add your \(service) API key in Settings → AI & Voices."
        case .unavailable(let why): why
        case .http(let code, let body): "The server returned \(code). \(body.prefix(300))"
        case .tooLong: "That passage was too long for the model."
        case .refused: "The model declined to process part of this script."
        }
    }
}

// MARK: - OpenRouter (OpenAI-compatible chat completions)

nonisolated struct OpenRouterClient: LLMClient {
    var apiKey: String
    var model: String

    var name: String { model }
    var preferredChunkLines: Int { 160 }

    func complete(system: String, user: String) async throws -> String {
        var request = URLRequest(url: OpenAICompatibleSpeechProvider.Flavor.openRouter.baseURL.appendingPathComponent("chat/completions"))
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        HTTP.addOpenRouterAttribution(to: &request)
        let body: [String: Any] = [
            "model": model,
            "temperature": 0,
            // Plain text: the prompts ask for one label per line, not JSON (JSON mode would make
            // some providers reject the request, and others invent a JSON shape).
            "messages": [
                ["role": "system", "content": system],
                ["role": "user", "content": user],
            ],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        try HTTP.check(response, data)

        struct Reply: Decodable {
            struct Choice: Decodable { struct Message: Decodable { var content: String? }; var message: Message }
            var choices: [Choice]
        }
        return try JSONDecoder().decode(Reply.self, from: data).choices.first?.message.content ?? ""
    }

    struct ModelInfo: Decodable, Identifiable, Hashable, Sendable {
        var id: String
        var name: String?
    }

    /// OpenRouter's chat models, by ID. (Speech models: `OpenRouterSpeechCatalog`.)
    static func models() async throws -> [ModelInfo] {
        let (data, response) = try await URLSession.shared.data(from: URL(string: "https://openrouter.ai/api/v1/models")!)
        try HTTP.check(response, data)
        struct List: Decodable { var data: [ModelInfo] }
        return try JSONDecoder().decode(List.self, from: data).data.sorted { $0.id < $1.id }
    }
}

// MARK: - Apple Intelligence (on-device Foundation Models)

nonisolated struct OnDeviceClient: LLMClient {
    var name: String { "Apple Intelligence" }
    /// The on-device model has a small context window, so chunks stay short.
    var preferredChunkLines: Int { 32 }

    static var availability: (isAvailable: Bool, reason: String) {
        switch SystemLanguageModel.default.availability {
        case .available: (true, "Ready")
        case .unavailable(let reason): (false, String(describing: reason)
            .replacingOccurrences(of: "deviceNotEligible", with: "This Mac doesn't support Apple Intelligence.")
            .replacingOccurrences(of: "appleIntelligenceNotEnabled", with: "Turn on Apple Intelligence in System Settings.")
            .replacingOccurrences(of: "modelNotReady", with: "The on-device model is still downloading."))
        }
    }

    /// Scripts are fiction and often contain swearing or conflict. We only ask the model to
    /// classify existing text, so use the guardrails Apple provides for content transformation.
    private static let model = SystemLanguageModel(useCase: .general, guardrails: .permissiveContentTransformations)

    func complete(system: String, user: String) async throws -> String {
        guard Self.availability.isAvailable else { throw LLMError.unavailable(Self.availability.reason) }
        // A fresh session per chunk keeps each request well inside the context window.
        let session = LanguageModelSession(model: Self.model, instructions: system)
        do {
            let response = try await session.respond(to: user, options: GenerationOptions(temperature: 0))
            return response.content
        } catch let error as LanguageModelSession.GenerationError {
            switch error {
            case .exceededContextWindowSize: throw LLMError.tooLong
            case .guardrailViolation, .refusal: throw LLMError.refused
            default: throw error
            }
        }
    }
}

// MARK: - HTTP helpers

nonisolated enum HTTP {
    static func check(_ response: URLResponse, _ data: Data) throws {
        guard let http = response as? HTTPURLResponse else { return }
        guard (200..<300).contains(http.statusCode) else {
            var message = String(decoding: data, as: UTF8.self)
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                if let error = json["error"] as? [String: Any], let m = error["message"] as? String { message = m }
                else if let detail = json["detail"] as? [String: Any], let m = detail["message"] as? String { message = m }
                else if let m = json["detail"] as? String { message = m }
            }
            throw LLMError.http(http.statusCode, message)
        }
    }

    /// OpenRouter's optional attribution headers (shown on openrouter.ai rankings).
    static func addOpenRouterAttribution(to request: inout URLRequest) {
        request.setValue("https://github.com/linelearner/linelearner", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("Line Learner", forHTTPHeaderField: "X-Title")
    }
}

// MARK: - Script analysis orchestration

/// The outcome of an AI pass, including how much of the script the model actually covered.
nonisolated struct AIRefinement: Sendable {
    var result: ParseResult
    var chunks: Int
    var failedChunks: Int
    var firstError: String?

    var summary: String? {
        guard failedChunks > 0 else { return nil }
        let reason = firstError.map { " (\($0))" } ?? ""
        return "AI checked \(chunks - failedChunks) of \(chunks) sections; the rest use the built-in reading\(reason)."
    }
}

/// Runs `AIAnalysis` chunks through an LLM with bounded concurrency, retries, and progress.
nonisolated enum ScriptAnalyzer {
    static func refine(
        raw: String,
        fallback: ParseResult,
        client: any LLMClient,
        progress: @Sendable @escaping (Double) -> Void
    ) async throws -> AIRefinement {
        let known = fallback.characters.map(\.name)
        let lines = AIAnalysis.numberedLines(raw)
        let chunks = AIAnalysis.chunks(for: raw, targetLines: client.preferredChunkLines, knownCharacters: known, guesses: fallback.lineGuesses)
        guard !chunks.isEmpty else { return AIRefinement(result: fallback, chunks: 0, failedChunks: 0) }

        let maxConcurrent = client is OnDeviceClient ? 1 : 4
        var responses: [AIAnalysis.Response] = []
        var done = 0
        var failures: [String] = []

        try await withThrowingTaskGroup(of: Result<[AIAnalysis.Response], Error>.self) { group in
            var next = 0
            func launch() {
                guard next < chunks.count else { return }
                let chunk = chunks[next]
                next += 1
                group.addTask {
                    do {
                        return .success(try await label(chunk, lines: lines, known: known, guesses: fallback.lineGuesses, client: client))
                    } catch {
                        return .failure(error)
                    }
                }
            }
            for _ in 0..<maxConcurrent { launch() }
            for try await result in group {
                switch result {
                case .success(let r): responses += r
                case .failure(let e): failures.append(e.localizedDescription)
                }
                done += 1
                progress(Double(done) / Double(chunks.count))
                try Task.checkCancellation()
                launch()
            }
        }

        if responses.isEmpty, let first = failures.first {
            throw LLMError.unavailable(first)
        }

        // Second pass: one focused question per line that's still undecided.
        let undecided = AIAnalysis.undecidedLines(responses: responses, guesses: fallback.lineGuesses).prefix(60)
        var focused: [AIAnalysis.Response.Label] = []
        for n in undecided {
            try Task.checkCancellation()
            let question = AIAnalysis.focusedQuestion(line: n, lines: lines, knownCharacters: known)
            if let reply = try? await client.complete(system: AIAnalysis.focusedSystemPrompt, user: question),
               let label = AIAnalysis.decodeFocused(reply, line: n) {
                focused.append(label)
            }
        }
        if !focused.isEmpty { responses.append(AIAnalysis.Response(labels: focused, characters: nil)) }
        return AIRefinement(result: AIAnalysis.assemble(raw: raw, responses: responses, fallback: fallback),
                            chunks: chunks.count, failedChunks: failures.count, firstError: failures.first)
    }

    /// Labels one chunk: retries once, and splits in half when the chunk is too long for the model.
    private static func label(_ chunk: AIAnalysis.Chunk, lines: [String], known: [String], guesses: [Int: LineGuess],
                              client: any LLMClient, depth: Int = 0) async throws -> [AIAnalysis.Response] {
        do {
            let reply = try await client.complete(system: AIAnalysis.systemPrompt, user: chunk.prompt)
            return [try AIAnalysis.decode(reply)]
        } catch LLMError.tooLong where chunk.lineNumbers.count > 4 && depth < 3 {
            let half = chunk.lineNumbers.count / 2
            let a = AIAnalysis.chunk(Array(chunk.lineNumbers[..<half]), lines: lines, knownCharacters: known, guesses: guesses)
            let b = AIAnalysis.chunk(Array(chunk.lineNumbers[half...]), lines: lines, knownCharacters: known, guesses: guesses)
            return try await label(a, lines: lines, known: known, guesses: guesses, client: client, depth: depth + 1)
                + label(b, lines: lines, known: known, guesses: guesses, client: client, depth: depth + 1)
        } catch is CancellationError {
            throw CancellationError()
        } catch where depth == 0 {
            // One retry for flaky replies (malformed output, transient network errors).
            let reply = try await client.complete(system: AIAnalysis.systemPrompt, user: chunk.prompt)
            return [try AIAnalysis.decode(reply)]
        }
    }
}
