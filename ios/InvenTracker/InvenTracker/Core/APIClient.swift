import Foundation
import CryptoKit

enum APIClientError: LocalizedError {
    case configuration(String)
    case server(String, String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .configuration(let message), .server(_, let message): message
        case .invalidResponse: "InvenTracker returned an unreadable response."
        }
    }

    var code: String {
        if case .server(let code, _) = self { return code }
        return "client_error"
    }
}

actor APIClient {
    private let credentials = CredentialStore()
    private let decoder = JSONDecoder()
    private let encoder = JSONEncoder()
    private var activeSession: FirebaseSession?
    private var authenticationGeneration = UUID()
    private var refreshTask: (id: UUID, task: Task<FirebaseSession, Error>)?
    private var pendingOperationIds: [String: String]
    private static let pendingOperationDefaultsKey = "inventracker.pending-stock-operations"

    init() {
        activeSession = credentials.load()
        if let data = UserDefaults.standard.data(forKey: Self.pendingOperationDefaultsKey),
           let saved = try? JSONDecoder().decode([String: String].self, from: data) {
            pendingOperationIds = saved
        } else {
            pendingOperationIds = [:]
        }
    }

    func workspaceCatalog(device: WorkspaceDevice, orgId: String) async throws -> WorkspaceCatalogResponse {
        try await send(path: "/api/v1/workspace/catalog?device=\(device.rawValue)", orgId: orgId)
    }
    func workspaceLayout(device: WorkspaceDevice, orgId: String) async throws -> WorkspaceLayoutResponse {
        try await send(path: "/api/v1/workspace/layout?device=\(device.rawValue)", orgId: orgId)
    }
    func saveWorkspaceLayout(_ layout: WorkspaceLayout, expectedRevision: Int) async throws -> WorkspaceLayoutCommit {
        try await send(path: "/api/v1/workspace/layout", method: "PUT", body: WorkspaceLayoutUpdate(expectedRevision: expectedRevision, layout: layout), orgId: layout.organizationId)
    }
    func workspaceWidgets(storeId: String, orgId: String, ids: [String]) async throws -> NativeWorkspaceData {
        var query = URLComponents(); query.queryItems = [URLQueryItem(name: "storeId", value: storeId), URLQueryItem(name: "widgets", value: ids.joined(separator: ","))]
        return try await send(path: "/api/v1/workspace/widgets?\(query.percentEncodedQuery ?? "")", orgId: orgId)
    }
    func workspaceInvalidation(storeId: String, orgId: String) async throws -> NativeWorkspaceInvalidation {
        var query = URLComponents(); query.queryItems = [URLQueryItem(name: "storeId", value: storeId)]
        return try await send(path: "/api/v1/workspace/invalidation?\(query.percentEncodedQuery ?? "")", orgId: orgId)
    }

    func storedSession() -> FirebaseSession? {
        if let activeSession { return activeSession }
        let restored = credentials.load()
        activeSession = restored
        return restored
    }

    func signIn(email: String, password: String) async throws -> FirebaseSession {
        authenticationGeneration = UUID()
        let generation = authenticationGeneration
        refreshTask?.task.cancel()
        refreshTask = nil
        guard !AppConfig.firebaseAPIKey.isEmpty else {
            throw APIClientError.configuration("The Firebase API key is missing from the app build settings.")
        }
        let endpoint = URL(string: "https://identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=\(AppConfig.firebaseAPIKey)")!
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try encoder.encode(FirebaseSignInRequest(email: email, password: password, returnSecureToken: true))
        let (data, response) = try await URLSession.shared.data(for: request)
        guard authenticationGeneration == generation else { throw CancellationError() }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw APIClientError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
                .flatMap { $0["error"] as? [String: Any] }?["message"] as? String
            throw APIClientError.server("firebase_auth", friendlyAuthMessage(message))
        }
        let result = try decoder.decode(FirebaseSignInResponse.self, from: data)
        let session = FirebaseSession(
            idToken: result.idToken,
            refreshToken: result.refreshToken,
            localId: result.localId,
            email: result.email,
            expiresAt: Date().addingTimeInterval(Double(result.expiresIn) ?? 3600)
        )
        activeSession = session
        credentials.save(session)
        return session
    }

    func signOut() {
        authenticationGeneration = UUID()
        refreshTask?.task.cancel()
        refreshTask = nil
        activeSession = nil
        credentials.clear()
    }

    func bootstrap(storeId: String? = nil) async throws -> WorkspaceBootstrap {
        var path = "/api/mobile/v1/bootstrap"
        if let storeId, !storeId.isEmpty { path += "?storeId=\(storeId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? storeId)" }
        let envelope: APIEnvelope<WorkspaceBootstrap> = try await send(path: path)
        return envelope.data
    }

    func submitSpotCheck(storeId: String, lines: [SpotCheckLine]) async throws {
        let payload = SpotCheckPayload(storeId: storeId, lines: lines)
        let key = try operationKey(kind: "spot-check", payload: payload)
        let body = SpotCheckRequest(operationId: operationId(for: key), storeId: storeId, lines: lines)
        let _: APIEnvelope<EmptyResponse> = try await send(path: "/api/mobile/v1/actions/spot-check", method: "POST", body: body)
        completeOperation(key)
    }

    func restock(storeId: String, lines: [RestockLine], commit: Bool) async throws -> RestockResult {
        let payload = RestockPayload(storeId: storeId, commit: commit, lines: lines)
        let key = try operationKey(kind: "restock", payload: payload)
        let body = RestockRequest(operationId: operationId(for: key), storeId: storeId, commit: commit, lines: lines)
        let envelope: APIEnvelope<RestockResult> = try await send(path: "/api/mobile/v1/actions/restock", method: "POST", body: body)
        completeOperation(key)
        return envelope.data
    }

    func recordWaste(storeId: String, lines: [WasteLine]) async throws {
        let payload = WastePayload(storeId: storeId, lines: lines)
        let key = try operationKey(kind: "waste", payload: payload)
        let _: APIEnvelope<EmptyResponse> = try await send(path: "/api/mobile/v1/actions/waste", method: "POST", body: WasteRequest(operationId: operationId(for: key), storeId: storeId, lines: lines))
        completeOperation(key)
    }

    func receive(storeId: String, lines: [ReceivingLine]) async throws {
        let payload = ReceivingPayload(storeId: storeId, lines: lines)
        let key = try operationKey(kind: "receive", payload: payload)
        let _: APIEnvelope<EmptyResponse> = try await send(path: "/api/mobile/v1/actions/receive", method: "POST", body: ReceivingRequest(operationId: operationId(for: key), storeId: storeId, lines: lines))
        completeOperation(key)
    }

    func transfer(storeId: String, line: TransferLine) async throws -> TransferResult {
        let payload = TransferPayload(storeId: storeId, itemId: line.itemId, quantity: line.quantity, source: line.source, destination: line.destination, batchId: line.batchId)
        let key = try operationKey(kind: "transfer", payload: payload)
        let envelope: APIEnvelope<TransferResult> = try await send(
            path: "/api/mobile/v1/actions/transfer",
            method: "POST",
            body: TransferRequest(
                operationId: operationId(for: key),
                storeId: storeId,
                itemId: line.itemId,
                quantity: line.quantity,
                source: line.source,
                destination: line.destination,
                batchId: line.batchId
            )
        )
        completeOperation(key)
        return envelope.data
    }

    func portion(storeId: String, request: PortionRequest) async throws -> PortionResult {
        let payload = PortionPayload(storeId: storeId, request: request)
        let key = try operationKey(kind: "portion", payload: payload)
        let envelope: APIEnvelope<PortionResult> = try await send(
            path: "/api/mobile/v1/actions/portion",
            method: "POST",
            body: PortionAPIRequest(
                operationId: operationId(for: key),
                storeId: storeId,
                itemId: request.itemId,
                sourceArea: request.sourceArea,
                sourceBatchId: request.sourceBatchId,
                portionWeight: request.portionWeight,
                portionCount: request.portionCount,
                expirationDate: request.expirationDate,
                packageBarcodePrefix: request.packageBarcodePrefix
            )
        )
        completeOperation(key)
        return envelope.data
    }

    func insights(storeId: String) async throws -> MobileInsights {
        let escapedStoreId = storeId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? storeId
        let envelope: APIEnvelope<MobileInsights> = try await send(path: "/api/mobile/v1/insights?storeId=\(escapedStoreId)")
        return envelope.data
    }

    func transitionOrder(id: String, storeId: String, action: String, reason: String? = nil, sentMethod: String? = nil) async throws -> OrderTransitionResult {
        let payload = OrderTransitionPayload(orderId: id, storeId: storeId, action: action, reason: reason, sentMethod: sentMethod)
        let key = try operationKey(kind: "order-\(action)", payload: payload)
        let body = OrderTransitionRequest(operationId: operationId(for: key), storeId: storeId, action: action, reason: reason, sentMethod: sentMethod)
        let response: APIEnvelope<OrderTransitionResult> = try await send(path: "/api/mobile/v1/orders/\(id)/transition", method: "POST", body: body)
        completeOperation(key)
        return response.data
    }

    func recommendOrder(storeId: String, vendorId: String) async throws -> MobileOrderRecommendation {
        let envelope: APIEnvelope<MobileOrderRecommendation> = try await send(
            path: "/api/mobile/v1/orders/recommend",
            method: "POST",
            body: OrderRecommendationRequest(storeId: storeId, vendorId: vendorId)
        )
        return envelope.data
    }

    func markNotificationsRead(ids: [String]) async throws {
        let _: APIEnvelope<EmptyResponse> = try await send(path: "/api/mobile/v1/notifications/read", method: "POST", body: NotificationReadRequest(ids: ids))
    }

    func updatePreferences(workShortcut: WorkShortcut) async throws -> MobilePreferences {
        let envelope: APIEnvelope<MobilePreferences> = try await send(
            path: "/api/mobile/v1/preferences",
            method: "PATCH",
            body: MobilePreferencesRequest(workShortcut: workShortcut.rawValue, theme: nil, savedThemes: nil)
        )
        return envelope.data
    }

    func updatePreferences(theme: MobileTheme, savedThemes: [MobileTheme]? = nil) async throws -> MobilePreferences {
        let envelope: APIEnvelope<MobilePreferences> = try await send(
            path: "/api/mobile/v1/preferences",
            method: "PATCH",
            body: MobilePreferencesRequest(workShortcut: nil, theme: theme, savedThemes: savedThemes)
        )
        return envelope.data
    }

    func assistantChats() async throws -> [AssistantChat] {
        let envelope: APIEnvelope<AssistantChatsPayload> = try await send(path: "/api/mobile/v1/assistant/chats")
        return envelope.data.chats
    }

    func assistantModelManifest() async throws -> AssistantModelManifest {
        let envelope: APIEnvelope<AssistantModelManifest> = try await send(path: "/api/mobile/v1/assistant/model")
        return envelope.data
    }

    func assistantBusinessContext() async throws -> AssistantContextPayload {
        let envelope: APIEnvelope<AssistantContextPayload> = try await send(path: "/api/mobile/v1/assistant/context")
        return envelope.data
    }

    func downloadAssistantModel(from remoteURL: URL) async throws -> URL {
        var session = try await validSession()
        func download(_ token: String) async throws -> (URL, HTTPURLResponse) {
            var request = URLRequest(url: remoteURL)
            request.timeoutInterval = 1800
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            try await AppCheckService.authorize(&request)
            let (url, response) = try await URLSession.shared.download(for: request)
            guard let http = response as? HTTPURLResponse else { throw APIClientError.invalidResponse }
            return (url, http)
        }
        var result = try await download(session.idToken)
        if result.1.statusCode == 401 {
            session = try await refresh(session)
            result = try await download(session.idToken)
        }
        guard (200..<300).contains(result.1.statusCode) else {
            throw APIClientError.server("model_download_failed", "The on-device model could not be downloaded.")
        }
        return result.0
    }

    func askAssistant(question: String, history: [AssistantHistoryLine]) async throws -> AssistantAnswer {
        try await send(path: "/api/ai/ask", method: "POST", body: AssistantAskRequest(question: question, history: history))
    }

    func saveAssistantChat(_ chat: AssistantChat) async throws {
        let _: APIEnvelope<AssistantChat> = try await send(path: "/api/mobile/v1/assistant/chats", method: "PUT", body: chat)
    }

    func deleteAssistantChat(_ id: String) async throws {
        let _: APIEnvelope<AssistantDeleteResult> = try await send(path: "/api/mobile/v1/assistant/chats/\(id)", method: "DELETE", body: Optional<EmptyRequest>.none)
    }

    private func send<Response: Decodable>(path: String, method: String = "GET", orgId: String? = nil) async throws -> Response {
        try await send(path: path, method: method, body: Optional<EmptyRequest>.none, orgId: orgId)
    }

    private func send<Response: Decodable, Body: Encodable>(path: String, method: String, body: Body?, orgId: String? = nil) async throws -> Response {
        let generation = authenticationGeneration
        var session = try await validSession()
        guard authenticationGeneration == generation else { throw CancellationError() }
        do {
            return try await perform(path: path, method: method, body: body, token: session.idToken, orgId: orgId)
        } catch let error as APIClientError where error.code == "invalid_session" || error.code == "unauthenticated" {
            guard authenticationGeneration == generation else { throw CancellationError() }
            session = try await refresh(session)
            guard authenticationGeneration == generation else { throw CancellationError() }
            return try await perform(path: path, method: method, body: body, token: session.idToken, orgId: orgId)
        }
    }

    private func perform<Response: Decodable, Body: Encodable>(path: String, method: String, body: Body?, token: String, orgId: String? = nil) async throws -> Response {
        guard let url = URL(string: path, relativeTo: AppConfig.baseURL)?.absoluteURL else { throw APIClientError.invalidResponse }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        try await AppCheckService.authorize(&request)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let orgId { request.setValue(orgId, forHTTPHeaderField: "x-inventracker-org") }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try encoder.encode(body)
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIClientError.invalidResponse }
        if http.statusCode == 409, path == "/api/v1/workspace/layout", method == "PUT" { return try decoder.decode(Response.self, from: data) }
        guard (200..<300).contains(http.statusCode) else {
            if let payload = try? decoder.decode(APIErrorEnvelope.self, from: data) {
                throw APIClientError.server(payload.error.code, payload.error.message)
            }
            if http.statusCode == 404, path.hasPrefix("/api/mobile/v1/preferences") {
                throw APIClientError.server(
                    "mobile_preferences_unavailable",
                    "Your InvenTracker server needs the latest mobile settings update."
                )
            }
            throw APIClientError.server("http_\(http.statusCode)", "The InvenTracker service could not complete the request.")
        }
        return try decoder.decode(Response.self, from: data)
    }

    private func validSession() async throws -> FirebaseSession {
        guard let session = activeSession ?? credentials.load() else {
            throw APIClientError.server("unauthenticated", "Sign in is required.")
        }
        activeSession = session
        return session.expiresAt.timeIntervalSinceNow < 90 ? try await refresh(session) : session
    }

    private func refresh(_ session: FirebaseSession) async throws -> FirebaseSession {
        guard activeSession?.localId == session.localId else { throw CancellationError() }
        if let refreshTask { return try await refreshTask.task.value }
        // Requests can fail with an old token after another request refreshed it.
        if let current = activeSession, current.idToken != session.idToken, current.expiresAt.timeIntervalSinceNow >= 90 {
            return current
        }
        let generation = authenticationGeneration
        let id = UUID()
        let task = Task { try await self.refreshToken(session, generation: generation) }
        refreshTask = (id, task)
        defer { if refreshTask?.id == id { refreshTask = nil } }
        return try await task.value
    }

    private func refreshToken(_ session: FirebaseSession, generation: UUID) async throws -> FirebaseSession {
        let endpoint = URL(string: "https://securetoken.googleapis.com/v1/token?key=\(AppConfig.firebaseAPIKey)")!
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var form = URLComponents()
        form.queryItems = [URLQueryItem(name: "grant_type", value: "refresh_token"), URLQueryItem(name: "refresh_token", value: session.refreshToken)]
        request.httpBody = form.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard authenticationGeneration == generation else { throw CancellationError() }
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw APIClientError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            // Connectivity and server errors must not erase a valid stored login.
            if [400, 401, 403].contains(http.statusCode) {
                activeSession = nil
                credentials.clear()
                throw APIClientError.server("invalid_session", "Your session expired. Sign in again.")
            }
            throw APIClientError.server("refresh_unavailable", "Couldn’t refresh your login. Try again when connected.")
        }
        let result = try decoder.decode(FirebaseRefreshResponse.self, from: data)
        let refreshed = FirebaseSession(
            idToken: result.idToken,
            refreshToken: result.refreshToken,
            localId: result.userId,
            email: session.email,
            expiresAt: Date().addingTimeInterval(Double(result.expiresIn) ?? 3600)
        )
        activeSession = refreshed
        credentials.save(refreshed)
        return refreshed
    }

    private func operationKey<Payload: Encodable>(kind: String, payload: Payload) throws -> String {
        guard legacyUnconfirmedOperationCount() == 0 else {
            throw APIClientError.server("unconfirmed_legacy_changes", "A previous version left unconfirmed changes on this iPhone. Review activity history from Account before saving another stock change.")
        }
        let canonical = JSONEncoder()
        canonical.outputFormatting = [.sortedKeys]
        let digest = SHA256.hash(data: try canonical.encode(payload))
        return "v2:\(activeSession?.localId ?? "unknown-user"):\(kind):\(digest.map { String(format: "%02x", $0) }.joined())"
    }

    func legacyUnconfirmedOperationCount() -> Int {
        guard let uid = activeSession?.localId else { return 0 }
        return pendingOperationIds.keys.filter { $0.hasPrefix(uid + ":") }.count
    }

    func clearReviewedLegacyOperations() {
        guard let uid = activeSession?.localId else { return }
        pendingOperationIds = pendingOperationIds.filter { !$0.key.hasPrefix(uid + ":") }
        persistPendingOperations()
    }

    private func operationId(for key: String) -> String {
        if let existing = pendingOperationIds[key] { return existing }
        let created = UUID().uuidString.lowercased()
        pendingOperationIds[key] = created
        persistPendingOperations()
        return created
    }

    private func completeOperation(_ key: String) {
        pendingOperationIds.removeValue(forKey: key)
        persistPendingOperations()
    }

    private func persistPendingOperations() {
        guard let data = try? encoder.encode(pendingOperationIds) else { return }
        UserDefaults.standard.set(data, forKey: Self.pendingOperationDefaultsKey)
    }

    private func friendlyAuthMessage(_ code: String?) -> String {
        switch code {
        case "INVALID_LOGIN_CREDENTIALS", "EMAIL_NOT_FOUND", "INVALID_PASSWORD": "The email or password is incorrect."
        case "USER_DISABLED": "This account has been disabled."
        case "TOO_MANY_ATTEMPTS_TRY_LATER": "Too many attempts. Please wait and try again."
        default: "Sign in could not be completed."
        }
    }
}

private struct SpotCheckPayload: Encodable { let storeId: String; let lines: [SpotCheckLine] }
private struct RestockPayload: Encodable { let storeId: String; let commit: Bool; let lines: [RestockLine] }
private struct WastePayload: Encodable { let storeId: String; let lines: [WasteLine] }
private struct ReceivingPayload: Encodable { let storeId: String; let lines: [ReceivingLine] }
private struct TransferPayload: Encodable { let storeId: String; let itemId: String; let quantity: Double; let source: String; let destination: String; let batchId: String? }
private struct PortionPayload: Encodable { let storeId: String; let request: PortionRequest }
private struct OrderTransitionPayload: Encodable { let orderId: String; let storeId: String; let action: String; let reason: String?; let sentMethod: String? }
private struct SpotCheckRequest: Encodable { let operationId: String; let storeId: String; let lines: [SpotCheckLine] }
private struct RestockRequest: Encodable { let operationId: String; let storeId: String; let commit: Bool; let lines: [RestockLine] }
private struct WasteRequest: Encodable { let operationId: String; let storeId: String; let lines: [WasteLine] }
private struct ReceivingRequest: Encodable { let operationId: String; let storeId: String; let lines: [ReceivingLine] }
private struct TransferRequest: Encodable {
    let operationId: String
    let storeId: String
    let itemId: String
    let quantity: Double
    let source: String
    let destination: String
    let batchId: String?
}
private struct PortionAPIRequest: Encodable {
    let operationId: String
    let storeId: String
    let itemId: String
    let sourceArea: String
    let sourceBatchId: String?
    let portionWeight: Double
    let portionCount: Int
    let expirationDate: String?
    let packageBarcodePrefix: String?
}
private struct OrderTransitionRequest: Encodable { let operationId: String; let storeId: String; let action: String; let reason: String?; let sentMethod: String? }
private struct OrderRecommendationRequest: Encodable { let storeId: String; let vendorId: String }
private struct NotificationReadRequest: Encodable { let ids: [String] }
private struct MobilePreferencesRequest: Encodable {
    let workShortcut: String?
    let theme: MobileTheme?
    let savedThemes: [MobileTheme]?
}
private struct FirebaseSignInRequest: Encodable { let email: String; let password: String; let returnSecureToken: Bool }
private struct EmptyRequest: Encodable {}
private struct EmptyResponse: Decodable {}
