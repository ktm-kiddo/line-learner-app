import Foundation

nonisolated enum VoiceError: LocalizedError {
    /// A cloud voice was asked for without being signed in.
    case signedOut(String)
    case unavailable(String)
    /// The server answered without any audio.
    case noAudio
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .signedOut(let service): "Sign in to \(service) in Settings → Voices to use its voices."
        case .unavailable(let why): why
        case .noAudio: "The voice server returned no audio."
        case .http(401, _): "Your OpenRouter sign-in is no longer valid. Sign in again in Settings → Voices."
        case .http(402, _): "Your OpenRouter account is out of credit. Add some in Settings → Voices."
        case .http(let code, let body): "The server returned \(code). \(body.prefix(300))"
        }
    }
}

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
            throw VoiceError.http(http.statusCode, message)
        }
    }

    /// OpenRouter's optional attribution headers (shown on openrouter.ai rankings).
    static func addOpenRouterAttribution(to request: inout URLRequest) {
        request.setValue("https://github.com/linelearner/linelearner", forHTTPHeaderField: "HTTP-Referer")
        request.setValue("Greenroom", forHTTPHeaderField: "X-Title")
    }
}
