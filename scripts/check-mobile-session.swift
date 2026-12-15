import Foundation

// The real AppSession is compiled against a controllable transport so late responses
// and network failures can be reproduced without a Firebase account or store writes.
enum APIClientError: LocalizedError {
    case server(String, String)
    case invalidResponse
    var code: String {
        if case .server(let code, _) = self { return code }
        return "client_error"
    }
}

actor APIClient {
    private var pending: [String: [CheckedContinuation<WorkspaceBootstrap, Error>]] = [:]
    private(set) var bootstrapCount = 0
    private(set) var transitionCount = 0
    private(set) var signOutCount = 0

    func pendingCount(_ store: String) -> Int { pending[store]?.count ?? 0 }
    func finish(_ store: String, result: Result<WorkspaceBootstrap, Error>) {
        precondition(pending[store]?.isEmpty == false, "No request waiting for \(store)")
        pending[store]!.removeFirst().resume(with: result)
    }

    func storedSession() -> FirebaseSession? {
        FirebaseSession(idToken: "test-token", refreshToken: "test-refresh", localId: "test-user", email: "test@example.invalid", expiresAt: Date().addingTimeInterval(3600))
    }

    func signIn(email: String, password: String) async throws -> FirebaseSession {
        fatalError("Unexpected transport call: signIn")
    }

    func signOut() {
        signOutCount += 1
    }

    func bootstrap(storeId: String? = nil) async throws -> WorkspaceBootstrap {
        return try await withCheckedThrowingContinuation { continuation in
            pending[storeId ?? "default", default: []].append(continuation)
            bootstrapCount += 1
        }
    }

    func submitSpotCheck(storeId: String, lines: [SpotCheckLine]) async throws {
        fatalError("Unexpected transport call: submitSpotCheck")
    }

    func restock(storeId: String, lines: [RestockLine], commit: Bool) async throws -> RestockResult {
        fatalError("Unexpected transport call: restock")
    }

    func recordWaste(storeId: String, lines: [WasteLine]) async throws {
        fatalError("Unexpected transport call: recordWaste")
    }

    func receive(storeId: String, lines: [ReceivingLine]) async throws {
        fatalError("Unexpected transport call: receive")
    }

    func transfer(storeId: String, line: TransferLine) async throws -> TransferResult {
        fatalError("Unexpected transport call: transfer")
    }

    func portion(storeId: String, request: PortionRequest) async throws -> PortionResult {
        fatalError("Unexpected transport call: portion")
    }

    func insights(storeId: String) async throws -> MobileInsights {
        fatalError("Unexpected transport call: insights")
    }

    func transitionOrder(id: String, storeId: String, action: String, reason: String? = nil, sentMethod: String? = nil) async throws -> OrderTransitionResult {
        transitionCount += 1
        return OrderTransitionResult(orderId: id, status: action == "approve" ? "Approved" : "Submitted")
    }

    func recommendOrder(storeId: String, vendorId: String) async throws -> MobileOrderRecommendation {
        fatalError("Unexpected transport call: recommendOrder")
    }

    func markNotificationsRead(ids: [String]) async throws {
        fatalError("Unexpected transport call: markNotificationsRead")
    }

    func updatePreferences(workShortcut: WorkShortcut) async throws -> MobilePreferences {
        fatalError("Unexpected transport call: updatePreferences")
    }

    func updatePreferences(theme: MobileTheme, savedThemes: [MobileTheme]? = nil) async throws -> MobilePreferences {
        fatalError("Unexpected transport call: updatePreferences")
    }

    func assistantChats() async throws -> [AssistantChat] {
        fatalError("Unexpected transport call: assistantChats")
    }

    func assistantModelManifest() async throws -> AssistantModelManifest {
        fatalError("Unexpected transport call: assistantModelManifest")
    }

    func assistantBusinessContext() async throws -> AssistantContextPayload {
        fatalError("Unexpected transport call: assistantBusinessContext")
    }

    func downloadAssistantModel(from remoteURL: URL) async throws -> URL {
        fatalError("Unexpected transport call: downloadAssistantModel")
    }

    func askAssistant(question: String, history: [AssistantHistoryLine]) async throws -> AssistantAnswer {
        fatalError("Unexpected transport call: askAssistant")
    }

    func saveAssistantChat(_ chat: AssistantChat) async throws {
        fatalError("Unexpected transport call: saveAssistantChat")
    }

    func deleteAssistantChat(_ id: String) async throws {
        fatalError("Unexpected transport call: deleteAssistantChat")
    }
}

@MainActor
final class OnDeviceAssistant {
    init(api: APIClient) {}
    func reset() {}
    func answer(question: String, history: [AssistantMessage]) async throws -> String { "Unused" }
}

@main
struct CheckMobileSession {
    @MainActor
    static func waitUntil(_ condition: @MainActor () async -> Bool) async {
        for _ in 0..<1000 {
            if await condition() { return }
            try? await Task.sleep(for: .milliseconds(2))
        }
        preconditionFailure("Timed out waiting for session work")
    }

    static func workspace(_ store: String) throws -> WorkspaceBootstrap {
        let value: [String: Any] = [
            "session": ["uid": "test-user", "email": "test@example.invalid", "orgId": "test-org", "member": [:], "permissions": []],
            "organization": ["id": "test-org"],
            "stores": [["id": "a", "name": "Store A"], ["id": "b", "name": "Store B"]],
            "selectedStoreId": store,
            "dashboard": ["activeItems": 1, "lowStockItems": 0, "openOrders": 1, "dueHealthChecks": 0, "unreadNotifications": 0],
            "inventory": [["id": "item-\(store)", "storeId": store, "name": "Test product"]],
            "orders": [["id": "order-1", "storeId": store, "status": "Draft"]],
            "healthChecks": [], "notifications": [],
            "preferences": ["workShortcut": "assistant"],
            "capabilities": ["canViewInventory": true, "canUpdateInventory": true]
        ]
        return try JSONDecoder().decode(WorkspaceBootstrap.self, from: JSONSerialization.data(withJSONObject: value))
    }

    @MainActor
    static func readySession() async throws -> AppSession {
        let session = AppSession()
        await waitUntil { await session.api.pendingCount("default") == 1 }
        await session.api.finish("default", result: .success(try workspace("a")))
        await waitUntil { session.phase == .ready }
        return session
    }

    @MainActor
    static func main() async throws {
        let session = try await readySession()
        precondition(!session.availableWorkShortcuts.contains(.assistant), "Disabled Assistant must not appear in tools or shortcut choices")
        precondition(session.workShortcut == .spotCheck, "An old Assistant shortcut must fall back to an accessible task")
        await session.loadAssistantChats()
        do {
            _ = try await session.askAssistant(chatId: nil, text: "Test")
            preconditionFailure("Disabled Assistant must reject calls before saving a chat or loading a model")
        } catch let error as APIClientError { precondition(error.code == "feature_unavailable") }
        precondition(session.assistantChats.isEmpty)
        let count = await session.api.bootstrapCount
        await session.refreshWorkspaceOnActivation()
        let activationCount = await session.api.bootstrapCount
        precondition(activationCount == count, "Fresh activation should reuse the bootstrap")

        let offline = Task { await session.loadWorkspace(storeId: "a", quiet: true) }
        await waitUntil { await session.api.pendingCount("a") == 1 }
        await session.api.finish("a", result: .failure(URLError(.notConnectedToInternet)))
        await offline.value
        precondition(session.phase == .ready && session.selectedStoreId == "a", "Quiet failure must retain the workspace")
        precondition(session.inventory.first?.id == "item-a")

        let old = Task { await session.loadWorkspace(storeId: "a", quiet: true) }
        await waitUntil { await session.api.pendingCount("a") == 1 }
        let change = Task { await session.selectStore("b") }
        await waitUntil { await session.api.pendingCount("b") == 1 }
        await session.api.finish("b", result: .success(try workspace("b")))
        await change.value
        await session.api.finish("a", result: .success(try workspace("a")))
        await old.value
        precondition(session.selectedStoreId == "b" && session.inventory.first?.id == "item-b", "Old refresh must not replace a new store")

        let pendingLogout = Task { await session.loadWorkspace(storeId: "b", quiet: true) }
        await waitUntil { await session.api.pendingCount("b") == 1 }
        await session.signOut()
        await session.api.finish("b", result: .success(try workspace("b")))
        await pendingLogout.value
        precondition(session.phase == .signedOut && session.workspace == nil, "Late response must not reopen a signed-out session")

        let orders = try await readySession()
        let approval = Task { try await orders.transitionOrder(orders.orders[0], action: "approve") }
        await waitUntil { await orders.api.pendingCount("a") == 1 }
        precondition(orders.orders.first?.status == "Approved", "Confirmed transition must update the detail before refresh")
        do {
            try await orders.transitionOrder(orders.orders[0], action: "approve")
            preconditionFailure("Concurrent operation must be rejected")
        } catch let error as APIClientError { precondition(error.code == "operation_in_progress") }
        await orders.api.finish("a", result: .failure(URLError(.timedOut)))
        try await approval.value
        precondition(orders.phase == .ready && orders.orders.first?.status == "Approved" && !orders.isWorking)

        let denied = Task { await orders.loadWorkspace(storeId: "a", quiet: true) }
        await waitUntil { await orders.api.pendingCount("a") == 1 }
        await orders.api.finish("a", result: .failure(APIClientError.server("store_access_denied", "Removed")))
        await denied.value
        precondition(orders.workspace == nil, "Access revocation must clear the workspace")
        if case .noAccess = orders.phase {} else { preconditionFailure("Revocation must show access state") }

        let line = SpotCheckLine(itemId: "item-a", expectedRevision: 4, frontStock: 2.5, backStock: 3, expirationDate: nil)
        let restored = try JSONDecoder().decode([SpotCheckLine].self, from: JSONEncoder().encode([line]))
        precondition(restored == [line], "Drafts must preserve count and revision precision")
        print("Mobile session passed: disabled Assistant and legacy shortcut fallback, retained offline workspace, fresh activation, late store response, sign-out race, current order status after refresh failure, duplicate action guard, access revocation and draft round trip.")
    }
}
