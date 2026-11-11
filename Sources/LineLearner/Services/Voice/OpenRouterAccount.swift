import AppKit
import Foundation
import Network
import Observation
import LineLearnerCore

/// Signing in to OpenRouter, which is where cloud voices come from (ElevenLabs, Google and others,
/// on one account). Sign-in happens in the browser: nobody copies or pastes a key, and there's no
/// Greenroom server in between. OpenRouter hands this Mac a key of its own, which the person
/// can see and revoke at openrouter.ai.
@Observable
final class OpenRouterAccount {
    private(set) var isSignedIn = OpenRouterKey.get() != nil
    /// The browser is open and we're waiting for the person to finish there.
    private(set) var isSigningIn = false
    /// Why the last attempt didn't work, in words for the person.
    var problem: String?
    /// Dollars this Mac's key has spent, once OpenRouter has said.
    private(set) var spent: Double?

    @ObservationIgnored private var attempt: Task<Void, Never>?
    /// Where the sign-in page is opened. Diagnostics visit it themselves instead of showing a browser.
    @ObservationIgnored var open: @MainActor @Sendable (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// Called on signing in or out, for the rest of the app to catch up (see `VoiceService.signInChanged`).
    @ObservationIgnored var onChange: () -> Void = {}

    static let creditsPage = URL(string: "https://openrouter.ai/credits")!
    static let keysPage = URL(string: "https://openrouter.ai/keys")!

    func signIn() {
        guard !isSigningIn else { return }
        isSigningIn = true
        problem = nil
        attempt = Task {
            defer { isSigningIn = false; attempt = nil }
            do {
                OpenRouterKey.set(try await Self.authorise(open: open))
                isSignedIn = true
                onChange()
                NSApp?.activate()
            } catch is CancellationError {
            } catch {
                problem = "Couldn't sign in. \(error.localizedDescription)"
            }
        }
    }

    func cancel() {
        attempt?.cancel()
    }

    /// Forgets the key on this Mac. (It stays listed at openrouter.ai until deleted there.)
    func signOut() {
        cancel()
        OpenRouterKey.set(nil)
        isSignedIn = false
        spent = nil
        onChange()
    }

    func refreshSpending() async {
        guard let key = OpenRouterKey.get() else { return }
        var request = URLRequest(url: OpenRouterProvider.baseURL.appendingPathComponent("key"))
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        struct Reply: Decodable { struct Info: Decodable { var usage: Double? }; var data: Info }
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return }
        if (response as? HTTPURLResponse)?.statusCode == 401 {
            // Deleted at openrouter.ai: signed out here too, rather than failing line by line.
            signOut()
            problem = "This Mac was signed out at openrouter.ai. Sign in again to use cloud voices."
            return
        }
        spent = (try? JSONDecoder().decode(Reply.self, from: data))?.data.usage
    }

    // MARK: The sign-in itself

    /// Opens OpenRouter's sign-in page, waits for the browser to come back to this Mac with a
    /// code, and swaps the code for a key.
    nonisolated static func authorise(open: @MainActor @Sendable (URL) -> Void) async throws -> String {
        let verifier = SignInCode.verifier()
        let state = UUID().uuidString
        let callback = try LoopbackCallback()
        let port = try await callback.start()

        var page = URLComponents(string: "https://openrouter.ai/auth")!
        page.queryItems = [
            URLQueryItem(name: "callback_url", value: "http://localhost:\(port)\(LoopbackCallback.path)"),
            URLQueryItem(name: "code_challenge", value: SignInCode.challenge(for: verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "key_label", value: "Greenroom"),
            URLQueryItem(name: "state", value: state),
        ]
        await open(page.url!)

        // OpenRouter's codes last ten minutes; nobody is still mid-sign-in after that.
        let giveUp = Task { try await Task.sleep(for: .seconds(600)); callback.stop() }
        defer { giveUp.cancel() }
        let query = try await callback.query()
        guard let code = query["code"], !code.isEmpty, query["state"] == state else {
            throw VoiceError.unavailable("OpenRouter didn't confirm the sign-in.")
        }
        return try await key(for: code, verifier: verifier)
    }

    nonisolated private static func key(for code: String, verifier: String) async throws -> String {
        var request = URLRequest(url: OpenRouterProvider.baseURL.appendingPathComponent("auth/keys"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: ["code": code, "code_verifier": verifier, "code_challenge_method": "S256"])
        let (data, response) = try await URLSession.shared.data(for: request)
        try HTTP.check(response, data)
        struct Reply: Decodable { var key: String }
        return try JSONDecoder().decode(Reply.self, from: data).key
    }
}

/// A web server of one page, reachable only from this Mac, that lives for one sign-in: the
/// browser is sent to it when the person has finished, carrying the code.
nonisolated final class LoopbackCallback: @unchecked Sendable {
    static let path = "/callback"

    private let listener: NWListener
    /// Everything below is only touched on this queue.
    private let queue = DispatchQueue(label: "org.linelearner.sign-in")
    private var started: CheckedContinuation<Int, Error>?
    private var outcome: Result<[String: String], Error>?
    private var waiter: CheckedContinuation<[String: String], Error>?

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.acceptLocalOnly = true
        listener = try NWListener(using: parameters)
    }

    /// Starts listening on a free port, and says which.
    func start() async throws -> Int {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                started = continuation
                listener.stateUpdateHandler = { [self] state in
                    guard let waiting = started else { return }
                    switch state {
                    case .ready:
                        started = nil
                        waiting.resume(returning: Int(listener.port?.rawValue ?? 0))
                    case .failed(let error):
                        started = nil
                        waiting.resume(throwing: error)
                    case .cancelled:
                        started = nil
                        waiting.resume(throwing: CancellationError())
                    default:
                        break
                    }
                }
                listener.newConnectionHandler = { [self] in serve($0) }
                listener.start(queue: queue)
            }
        }
    }

    /// What the browser brought back ("code", "state"). Throws `CancellationError` when stopped.
    func query() async throws -> [String: String] {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    if let outcome { continuation.resume(with: outcome) } else { waiter = continuation }
                }
            }
        } onCancel: {
            stop()
        }
    }

    func stop() {
        finish(.failure(CancellationError()))
    }

    private func finish(_ result: Result<[String: String], Error>) {
        queue.async { [self] in
            guard outcome == nil else { return }
            outcome = result
            waiter?.resume(with: result)
            waiter = nil
            listener.cancel()
        }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [self] data, _, _, _ in
            let query = SignInCode.query(fromRequest: String(decoding: data ?? Data(), as: UTF8.self), path: Self.path)
            let reply = query == nil
                ? "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                : "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(Self.page.utf8.count)\r\nConnection: close\r\n\r\n\(Self.page)"
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            if let query { finish(.success(query)) }
        }
    }

    private static let page = """
    <!doctype html><html><head><meta charset="utf-8"><title>Greenroom</title>
    <meta name="viewport" content="width=device-width, initial-scale=1">
    <style>body{font:17px -apple-system,system-ui,sans-serif;display:grid;place-items:center;height:90vh;margin:0;text-align:center}
    @media(prefers-color-scheme:dark){body{background:#1c1c1e;color:#fff}}p{opacity:.6}</style></head>
    <body><div><h2>You're signed in</h2><p>You can close this tab and go back to Greenroom.</p></div></body></html>
    """
}

/// The key OpenRouter issued this Mac, in a file only the current user can read:
/// `~/Library/Application Support/LineLearner/api-keys.json` (permissions 600).
///
/// Not the Keychain: this app is ad-hoc signed, so every rebuild looks like a new app to macOS
/// and the Keychain asked for the password on each launch. The key still never goes into
/// scripts, packages or UserDefaults.
enum OpenRouterKey {
    private static let fileURL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("LineLearner/api-keys.json")
    private static let name = "openrouter"
    private static var cache: [String: String]?

    static func get() -> String? {
        let value = load()[name]
        return (value?.isEmpty ?? true) ? nil : value
    }

    static func set(_ value: String?) {
        var keys = load()
        keys[name] = value
        cache = keys
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(keys) else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    private static func load() -> [String: String] {
        if let cache { return cache }
        let keys = (try? Data(contentsOf: fileURL)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        cache = keys
        return keys
    }
}
