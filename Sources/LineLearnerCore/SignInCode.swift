import CryptoKit
import Foundation

/// The pieces of a browser sign-in (OAuth with PKCE) that involve no network: the secret the app
/// keeps, the challenge the browser carries, and reading what the browser hands back.
public enum SignInCode {
    /// A fresh secret, kept by the app and shown only when swapping the code for a key.
    public static func verifier() -> String {
        var generator = SystemRandomNumberGenerator()
        return base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }

    /// What goes in the sign-in address: the verifier's SHA-256, so the address gives nothing away.
    public static func challenge(for verifier: String) -> String {
        base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
    }

    /// The query of the browser's request back to the app ("GET /callback?code=…&state=… HTTP/1.1"),
    /// or nil for a request to anywhere else (a browser also asks for /favicon.ico).
    public static func query(fromRequest request: String, path: String = "/callback") -> [String: String]? {
        let parts = request.prefix { !$0.isNewline }.split(separator: " ")
        guard parts.count >= 2, parts[0] == "GET", let target = URLComponents(string: "http://localhost" + parts[1]),
              target.path == path else { return nil }
        var query: [String: String] = [:]
        for item in target.queryItems ?? [] { query[item.name] = item.value ?? "" }
        return query
    }

    static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
