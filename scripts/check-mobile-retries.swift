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


final class RetryProtocol: URLProtocol, @unchecked Sendable {
    static let lock = NSLock()
    static var operationIDs: [String] = []
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                data.append(contentsOf: buffer.prefix(n))
            }
        }
        if let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let id = body["operationId"] as? String {
            Self.lock.lock()
            Self.operationIDs.append(id)
            Self.lock.unlock()
        }
        client?.urlProtocol(self, didFailWithError: URLError(.networkConnectionLost))
    }
    override func stopLoading() {}
}
@main struct CheckRetry {
    static func main() async throws {
        let key = "inventracker.pending-stock-operations"
        let saved = UserDefaults.standard.data(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
            URLProtocol.unregisterClass(RetryProtocol.self)
        }
        UserDefaults.standard.removeObject(forKey: key)
        URLProtocol.registerClass(RetryProtocol.self)
        CredentialStore.session = FirebaseSession(idToken: "test", refreshToken: "test", localId: "retry-check", email: "retry@example.invalid", expiresAt: Date().addingTimeInterval(3600))
        UserDefaults.standard.set(try JSONEncoder().encode(["retry-check:receive:old": "old-command", "other-user:receive:old": "another-command"]), forKey: key)
        let legacy = APIClient()
        let legacyCount = await legacy.legacyUnconfirmedOperationCount()
        precondition(legacyCount == 1)
        do {
            try await legacy.receive(storeId: "test-store", lines: [ReceivingLine(itemId: "test-item", quantity: 0.5, expirationDate: nil)])
            preconditionFailure("An ambiguous old command must not be silently retried under a new ID")
        } catch let error as APIClientError { precondition(error.code == "unconfirmed_legacy_changes") }
        precondition(RetryProtocol.operationIDs.isEmpty, "An unreviewed legacy change must not send a stock write")
        await legacy.clearReviewedLegacyOperations()
        let remaining = try JSONDecoder().decode([String: String].self, from: UserDefaults.standard.data(forKey: key)!)
        precondition(remaining == ["other-user:receive:old": "another-command"], "Recovery must only clear the current user's reviewed legacy notices")
        let api = APIClient()
        let line = ReceivingLine(itemId: "test-item", quantity: 2.5, expirationDate: "2027-01-01", orderId: "test-order", orderLineId: "line-1", receivedOrderQuantity: 0.5)
        for _ in 0..<20 { try? await api.receive(storeId: "test-store", lines: [line]) }
        let restarted = APIClient()
        for _ in 0..<10 { try? await restarted.receive(storeId: "test-store", lines: [line]) }
        let ids = RetryProtocol.operationIDs
        precondition(ids.count == 30 && Set(ids).count == 1, "Identical retries must reuse the same ID, including after client recreation")
        precondition(StockQuantityEntry.parse("0.5", locale: Locale(identifier: "en_US")) == 0.5)
        precondition(StockQuantityEntry.parse(",5", locale: Locale(identifier: "de_DE")) == 0.5)
        precondition(StockQuantityEntry.parse("1.234", locale: Locale(identifier: "en_US")) == 1.234)
        for invalid in ["", "NaN", "1abc", "1e3", "-1", "1.2345"] {
            precondition(StockQuantityEntry.parse(invalid, locale: Locale(identifier: "en_US")) == nil)
        }
        precondition(StockQuantityEntry.valid(0.001, minimum: 0.001))
        precondition(!StockQuantityEntry.valid(0, minimum: 0.001))
        precondition(!StockQuantityEntry.valid(.nan) && !StockQuantityEntry.valid(100_001))
        print("Identical receiving retry attempts: \(ids.count), distinct operation IDs: \(Set(ids).count)")
        print(Set(ids).count == 1 ? "Retry identity stable" : "BLOCKER: identical retry generates a new operation ID")
    }
}
