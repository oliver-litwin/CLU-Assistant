import Foundation
import Network
import AppKit
import CryptoKit
import Security

/// Google OAuth 2.0 "installed app" loopback flow (RFC 8252), used to get a
/// free, direct Gmail + Drive read grant for the Attention Board. No
/// Anthropic/Claude API involved anywhere in this file — token exchange
/// talks only to https://oauth2.googleapis.com and https://accounts.google.com.
///
/// SETUP (one-time, free, done by the user in Google Cloud Console):
///  1. console.cloud.google.com -> create a project (or reuse one).
///  2. Enable "Gmail API" and "Google Drive API".
///  3. OAuth consent screen -> User type "External" -> add yourself as a
///     Test user (keeps it in "Testing" mode, which is free and has no
///     verification review needed for personal use).
///  4. Credentials -> Create Credentials -> OAuth client ID -> Application
///     type "Desktop app". Copy the Client ID (and Client Secret — for a
///     Desktop-app client this secret is not treated as confidential by
///     Google, it's fine to ship in the app binary).
///  5. Either paste both into CLU > Settings > Attention Board, or put
///     them in ~/Desktop/CLU/Config/google-oauth.env as
///     GOOGLE_CLIENT_ID="..." and GOOGLE_CLIENT_SECRET="..." so the build
///     script embeds them in the app's Info.plist.
///
/// Credentials are never stored in source code, so the repository can be
/// published without leaking them.
enum GoogleOAuthConfig {
    /// UserDefaults keys used by the Settings window.
    static let clientIDKey = "clu.google.clientID"
    static let clientSecretKey = "clu.google.clientSecret"

    /// Settings value first, then the value the build script embedded.
    static var clientID: String { value(defaultsKey: clientIDKey, plistKey: "CLUGoogleClientID") }
    static var clientSecret: String { value(defaultsKey: clientSecretKey, plistKey: "CLUGoogleClientSecret") }

    private static func value(defaultsKey: String, plistKey: String) -> String {
        let fromSettings = (UserDefaults.standard.string(forKey: defaultsKey) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !fromSettings.isEmpty { return fromSettings }
        return ((Bundle.main.object(forInfoDictionaryKey: plistKey) as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Read-only scopes are all the Attention Board needs.
    static let scopes = [
        "https://www.googleapis.com/auth/gmail.readonly",
        "https://www.googleapis.com/auth/drive.readonly"
    ]

    static var isConfigured: Bool {
        !clientID.isEmpty && !clientSecret.isEmpty
    }
}

enum GoogleOAuthError: LocalizedError {
    case notConfigured
    case listenerFailed
    case userCancelled
    case stateMismatch
    case noAuthCode
    case tokenExchangeFailed(String)
    case noRefreshToken

    var errorDescription: String? {
        switch self {
        case .notConfigured: return "Google sign-in isn't set up. Add a client ID and secret in Settings > Attention Board."
        case .listenerFailed: return "Couldn't start the local OAuth listener."
        case .userCancelled: return "Sign-in was cancelled."
        case .stateMismatch: return "OAuth state mismatch — sign-in aborted for safety."
        case .noAuthCode: return "Google didn't return an authorization code."
        case .tokenExchangeFailed(let msg): return "Token exchange failed: \(msg)"
        case .noRefreshToken: return "No refresh token stored — sign in again."
        }
    }
}

@MainActor
final class GoogleOAuthService: ObservableObject {
    static let shared = GoogleOAuthService()

    @Published var isSignedIn: Bool = false
    @Published var lastError: String?

    private let refreshTokenKey = "google_refresh_token"
    private var accessToken: String?
    private var accessTokenExpiry: Date?
    /// Shared in-flight refresh so the Attention Board's three parallel
    /// fetches trigger one token refresh, not three.
    private var refreshTask: Task<String, Error>?

    private init() {
        isSignedIn = KeychainHelper.get(refreshTokenKey) != nil
    }

    func signOut() {
        KeychainHelper.delete(refreshTokenKey)
        accessToken = nil
        accessTokenExpiry = nil
        isSignedIn = false
    }

    /// Runs the full loopback OAuth flow: opens the system browser for
    /// consent, catches the redirect locally, exchanges the code for
    /// tokens, and stores the refresh token in the Keychain.
    func signIn() async throws {
        guard GoogleOAuthConfig.isConfigured else { throw GoogleOAuthError.notConfigured }

        let verifier = Self.randomURLSafeString(length: 64)
        let challenge = Self.codeChallenge(for: verifier)
        let state = Self.randomURLSafeString(length: 24)

        let (port, codeFuture) = try await Self.startLoopbackListener(expectedState: state)
        let redirectURI = "http://127.0.0.1:\(port)/oauth/callback"

        var comps = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: GoogleOAuthConfig.clientID),
            URLQueryItem(name: "redirect_uri", value: redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: GoogleOAuthConfig.scopes.joined(separator: " ")),
            URLQueryItem(name: "code_challenge", value: challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "state", value: state)
        ]
        guard let authURL = comps.url else { throw GoogleOAuthError.listenerFailed }
        NSWorkspace.shared.open(authURL)

        let code = try await codeFuture.value

        let tokens = try await Self.exchangeCode(code, verifier: verifier, redirectURI: redirectURI)
        guard let refreshToken = tokens.refreshToken else { throw GoogleOAuthError.noRefreshToken }

        KeychainHelper.set(refreshToken, forKey: refreshTokenKey)
        accessToken = tokens.accessToken
        accessTokenExpiry = Date().addingTimeInterval(TimeInterval(tokens.expiresIn))
        isSignedIn = true
    }

    /// Returns a valid access token, refreshing via the stored refresh
    /// token if needed. Throws if the user has never signed in.
    func validAccessToken() async throws -> String {
        if let token = accessToken, let expiry = accessTokenExpiry, expiry > Date().addingTimeInterval(60) {
            return token
        }
        if let inFlight = refreshTask {
            return try await inFlight.value
        }
        guard let refreshToken = KeychainHelper.get(refreshTokenKey) else {
            throw GoogleOAuthError.noRefreshToken
        }
        let task = Task<String, Error> {
            let tokens = try await Self.refresh(refreshToken: refreshToken)
            self.accessToken = tokens.accessToken
            self.accessTokenExpiry = Date().addingTimeInterval(TimeInterval(tokens.expiresIn))
            self.isSignedIn = true
            return tokens.accessToken
        }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    // MARK: - Token exchange

    private struct TokenResponse {
        let accessToken: String
        let expiresIn: Int
        let refreshToken: String?
    }

    private static func exchangeCode(_ code: String, verifier: String, redirectURI: String) async throws -> TokenResponse {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let params = [
            "code": code,
            "client_id": GoogleOAuthConfig.clientID,
            "client_secret": GoogleOAuthConfig.clientSecret,
            "redirect_uri": redirectURI,
            "grant_type": "authorization_code",
            "code_verifier": verifier
        ]
        req.httpBody = formEncode(params)
        return try await send(req)
    }

    private static func refresh(refreshToken: String) async throws -> TokenResponse {
        var req = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let params = [
            "refresh_token": refreshToken,
            "client_id": GoogleOAuthConfig.clientID,
            "client_secret": GoogleOAuthConfig.clientSecret,
            "grant_type": "refresh_token"
        ]
        req.httpBody = formEncode(params)
        var resp = try await send(req)
        // Google doesn't resend the refresh token on refresh; keep the caller's.
        if resp.refreshToken == nil { resp = TokenResponse(accessToken: resp.accessToken, expiresIn: resp.expiresIn, refreshToken: refreshToken) }
        return resp
    }

    private static func send(_ req: URLRequest) async throws -> TokenResponse {
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "unknown error"
            throw GoogleOAuthError.tokenExchangeFailed(body)
        }
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let accessToken = json["access_token"] as? String
        else {
            throw GoogleOAuthError.tokenExchangeFailed("Malformed response")
        }
        let expiresIn = (json["expires_in"] as? Int) ?? 3600
        let refreshToken = json["refresh_token"] as? String
        return TokenResponse(accessToken: accessToken, expiresIn: expiresIn, refreshToken: refreshToken)
    }

    private static func formEncode(_ params: [String: String]) -> Data {
        params.map { key, value in
            let allowed = CharacterSet.urlQueryAllowed.subtracting(CharacterSet(charactersIn: "+&="))
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(key)=\(v)"
        }.joined(separator: "&").data(using: .utf8)!
    }

    // MARK: - PKCE helpers

    private static func randomURLSafeString(length: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: - Loopback listener

    /// Starts an ephemeral HTTP listener on 127.0.0.1, returns its port plus
    /// a Task that resolves to the authorization `code` once Google
    /// redirects the system browser back to it.
    private static func startLoopbackListener(expectedState: String) async throws -> (Int, Task<String, Error>) {
        // Loopback only (RFC 8252 §7.3). The old listener bound every
        // interface, so anything on the same Wi-Fi could hit the callback port.
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        let listener = try NWListener(using: parameters, on: .any)

        let codeTask = Task<String, Error> {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                let once = ResumeOnce(continuation)

                listener.newConnectionHandler = { connection in
                    connection.start(queue: .main)
                    receiveHTTPRequest(on: connection) { requestLine in
                        defer {
                            connection.cancel()
                            listener.cancel()
                        }
                        guard let requestLine,
                              let path = requestLine.split(separator: " ").dropFirst().first
                        else {
                            once.resume(.failure(GoogleOAuthError.noAuthCode))
                            return
                        }
                        let full = "http://127.0.0.1\(path)"
                        guard let comps = URLComponents(string: full) else {
                            once.resume(.failure(GoogleOAuthError.noAuthCode))
                            return
                        }
                        let items = comps.queryItems ?? []
                        let state = items.first(where: { $0.name == "state" })?.value
                        guard state == expectedState else {
                            once.resume(.failure(GoogleOAuthError.stateMismatch))
                            return
                        }
                        if let error = items.first(where: { $0.name == "error" })?.value {
                            once.resume(.failure(GoogleOAuthError.tokenExchangeFailed(error)))
                            return
                        }
                        guard let code = items.first(where: { $0.name == "code" })?.value else {
                            once.resume(.failure(GoogleOAuthError.noAuthCode))
                            return
                        }
                        once.resume(.success(code))
                    }
                }
                listener.stateUpdateHandler = { state in
                    if case .failed = state { once.resume(.failure(GoogleOAuthError.listenerFailed)) }
                }
                listener.start(queue: .main)
            }
        }

        // Wait briefly for the listener to bind and report its port.
        for _ in 0..<50 {
            if let port = listener.port?.rawValue, port != 0 { return (Int(port), codeTask) }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw GoogleOAuthError.listenerFailed
    }

    private nonisolated static func receiveHTTPRequest(on connection: NWConnection, completion: @escaping @Sendable (String?) -> Void) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, error in
            guard error == nil, let data, let text = String(data: data, encoding: .utf8) else {
                completion(nil)
                return
            }
            let requestLine = text.split(separator: "\r\n").first.map(String.init)

            let body = """
            <html><body style="font-family: -apple-system, sans-serif; text-align:center; padding-top: 80px;">
            <h2>You're signed in.</h2><p>You can close this tab and go back to CLU</p>
            </body></html>
            """
            let response = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            connection.send(content: response.data(using: .utf8), completion: .contentProcessed { _ in
                completion(requestLine)
            })
        }
    }
}

/// Resumes a continuation at most once, from whichever callback gets there
/// first (the listener's request handler or its failure handler).
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String, Error>?

    init(_ continuation: CheckedContinuation<String, Error>) {
        self.continuation = continuation
    }

    func resume(_ result: Result<String, Error>) {
        lock.withLock {
            continuation?.resume(with: result)
            continuation = nil
        }
    }
}
