import Foundation

// Compile with the actual APIClient and models. Credentials and attestation use
// in-memory substitutes, while URLProtocol intercepts every network request.
final class CredentialStore {
    static var session: FirebaseSession?
    func load() -> FirebaseSession? { Self.session }
    func save(_ session: FirebaseSession) { Self.session = session }
    func clear() { Self.session = nil }
}

enum AppConfig {
    static let baseURL = URL(string: "https://app.invalid")!
    static let firebaseAPIKey = "test-key"
}
enum AppCheckService {
    static func authorize(_ request: inout URLRequest) async throws {}
}

final class AuthTestProtocol: URLProtocol, @unchecked Sendable {
    enum Mode { case success, unavailable, delayed }
    private static let lock = NSLock()
    private static var mode: Mode = .success
    private static var refreshes = 0
    private static var gate = DispatchSemaphore(value: 0)

    static func reset(_ mode: Mode) {
        lock.lock()
        self.mode = mode
        refreshes = 0
        gate = DispatchSemaphore(value: 0)
        lock.unlock()
    }
    static var refreshCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return refreshes
    }
    static func release() { gate.signal() }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let url = request.url!
        if url.host == "securetoken.googleapis.com" {
            Self.lock.lock()
            Self.refreshes += 1
            let mode = Self.mode
            let gate = Self.gate
            Self.lock.unlock()
            DispatchQueue.global().async { [self] in
                if mode == .delayed { _ = gate.wait(timeout: .now() + 5) }
                let status = mode == .unavailable ? 503 : 200
                respond(status, json: "{\"id_token\":\"fresh-token\",\"refresh_token\":\"test-refresh\",\"user_id\":\"test-user\",\"expires_in\":\"3600\"}")
            }
        } else if url.host == "app.invalid" {
            respond(200, json: "{\"apiVersion\":\"1\",\"serverTime\":\"test\",\"data\":{\"deleted\":true}}")
        } else {
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
        }
    }
    override func stopLoading() {}

    private func respond(_ status: Int, json: String) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Cache-Control": "no-store"] )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@main
struct CheckMobileAuth {
    static func expiredSession() -> FirebaseSession {
        FirebaseSession(idToken: "old-token", refreshToken: "test-refresh", localId: "test-user", email: "test@example.invalid", expiresAt: .distantPast)
    }
    static func waitForRefresh() async {
        for _ in 0..<500 {
            if AuthTestProtocol.refreshCount > 0 { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        preconditionFailure("Token refresh did not start")
    }
    static func main() async throws {
        precondition(URLProtocol.registerClass(AuthTestProtocol.self))
        defer { URLProtocol.unregisterClass(AuthTestProtocol.self) }
        AuthTestProtocol.reset(.delayed)
        CredentialStore.session = expiredSession()
        let api = APIClient()
        let first = Task { try await api.deleteAssistantChat("test-one") }
        let second = Task { try await api.deleteAssistantChat("test-two") }
        await waitForRefresh()
        try await Task.sleep(for: .milliseconds(30))
        AuthTestProtocol.release()
        try await first.value
        try await second.value
        precondition(AuthTestProtocol.refreshCount == 1, "Concurrent requests must share one refresh")

        AuthTestProtocol.reset(.unavailable)
        CredentialStore.session = expiredSession()
        let offline = APIClient()
        do {
            try await offline.deleteAssistantChat("test")
            preconditionFailure("503 must fail the request")
        } catch let error as APIClientError { precondition(error.code == "refresh_unavailable") }
        let retained = await offline.storedSession()
        precondition(retained != nil && CredentialStore.session != nil, "Temporary refresh failure must retain login")

        AuthTestProtocol.reset(.delayed)
        CredentialStore.session = expiredSession()
        let signingOut = APIClient()
        let pending = Task { try await signingOut.deleteAssistantChat("test") }
        await waitForRefresh()
        await signingOut.signOut()
        AuthTestProtocol.release()
        do {
            try await pending.value
            preconditionFailure("A cancelled refresh must not complete an authenticated request")
        } catch {}
        let restored = await signingOut.storedSession()
        precondition(restored == nil && CredentialStore.session == nil, "Late token response must not restore a signed-out login")
        print("Mobile authentication passed: shared token refresh, retained login during server failure, and no credential resurrection after sign-out.")
    }
}
