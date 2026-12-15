import Combine
import Foundation

@MainActor
final class AppSession: ObservableObject {
    enum Phase: Equatable {
        case launching
        case signedOut
        case authenticating
        case loadingWorkspace
        case ready
        case noAccess(String)
        case failed(String)
    }

    @Published private(set) var phase: Phase = .launching
    @Published private(set) var workspace: WorkspaceBootstrap?
    @Published private(set) var mobilePreferences = MobilePreferences()
    @Published var selectedStoreId = ""
    @Published var toast: String?
    @Published var isWorking = false
    @Published var assistantChats: [AssistantChat] = []
    let onDeviceAssistant: OnDeviceAssistant

    let api: APIClient
    private var authenticationGeneration = UUID()
    private var workspaceRequestID = UUID()
    private var workspaceLoadTask: Task<WorkspaceBootstrap, Error>?
    private var lastWorkspaceLoadAt: Date?
    private var activationRefreshInProgress = false
    private(set) var sortedInventory: [InventoryItem] = []
    private let localPreferencesKey = "inventraker.mobile-preferences.v2"

    var inventory: [InventoryItem] { workspace?.inventory ?? [] }
    var batches: [InventoryBatch] { workspace?.batches ?? [] }
    var orders: [OrderDraft] { workspace?.orders ?? [] }
    var capabilities: MobileCapabilities {
        guard let workspace else { return .none }
        return workspace.capabilities ?? .legacy(member: workspace.session.member, permissions: workspace.session.permissions)
    }
    var canViewInventory: Bool { capabilities.canViewInventory }
    var canUpdateInventory: Bool { capabilities.canUpdateInventory }
    var canViewOrders: Bool { capabilities.canViewOrders }
    var canSubmitOrders: Bool { capabilities.canSubmitOrders }
    var canViewHealthChecks: Bool { capabilities.canViewHealthChecks }
    var canViewInsights: Bool { capabilities.canViewInsights }
    var hasWorkAccess: Bool { !availableWorkShortcuts.isEmpty }
    var workShortcut: WorkShortcut {
        mobilePreferences.workShortcut != .work && canUseWorkShortcut(mobilePreferences.workShortcut)
            ? mobilePreferences.workShortcut
            : defaultWorkShortcut
    }
    var theme: MobileTheme { mobilePreferences.theme ?? .standard }
    var availableThemes: [MobileTheme] {
        var themes: [MobileTheme] = []
        for candidate in MobileTheme.websitePresets + mobilePreferences.savedThemes + [theme] {
            let name = candidate.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
            if let index = themes.firstIndex(where: {
                ($0.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "") == name
            }) {
                themes[index] = candidate
            } else {
                themes.append(candidate)
            }
        }
        return themes
    }

    var availableWorkShortcuts: [WorkShortcut] {
        WorkShortcut.allCases.filter { $0 != .work && canUseWorkShortcut($0) }
    }

    private var defaultWorkShortcut: WorkShortcut {
        if canUpdateInventory { return .spotCheck }
        if canViewOrders { return .orders }
        if canViewHealthChecks { return .healthChecks }
        if canViewInsights { return .insights }
        return .inventory
    }

    init() {
        let api = APIClient()
        self.api = api
        self.onDeviceAssistant = OnDeviceAssistant(api: api)
        Task { await restore() }
    }

    func restore() async {
        let generation = authenticationGeneration
        let stored = await api.storedSession()
        guard authenticationGeneration == generation else { return }
        guard stored != nil else {
            phase = .signedOut
            return
        }
        await loadWorkspace()
    }

    func signIn(email: String, password: String) async {
        let generation = UUID()
        authenticationGeneration = generation
        invalidateWorkspaceLoad()
        clearWorkspace()
        phase = .authenticating
        do {
            _ = try await api.signIn(email: email.trimmingCharacters(in: .whitespacesAndNewlines), password: password)
            guard authenticationGeneration == generation else { return }
            await loadWorkspace()
        } catch {
            guard authenticationGeneration == generation else { return }
            phase = .signedOut
            toast = error.localizedDescription
        }
    }

    func loadWorkspace(storeId: String? = nil, quiet: Bool = false) async {
        guard !quiet || phase == .ready else { return }
        invalidateWorkspaceLoad()
        let requestID = workspaceRequestID
        let generation = authenticationGeneration
        // A refresh of the current store keeps mounted screens and unfinished work.
        let retainingWorkspace = workspace != nil && (storeId == nil || storeId == selectedStoreId)
        if !retainingWorkspace { phase = .loadingWorkspace }
        let task = Task { try await api.bootstrap(storeId: storeId) }
        workspaceLoadTask = task
        defer {
            if workspaceRequestID == requestID { workspaceLoadTask = nil }
        }
        do {
            let data = try await task.value
            guard workspaceRequestID == requestID, authenticationGeneration == generation, !Task.isCancelled else { return }
            sortedInventory = data.inventory.sorted { $0.name < $1.name }
            workspace = data
            mobilePreferences = loadLocalPreferences() ?? data.preferences ?? MobilePreferences()
            selectedStoreId = data.selectedStoreId
            lastWorkspaceLoadAt = Date()
            phase = .ready
        } catch {
            guard workspaceRequestID == requestID, authenticationGeneration == generation, !Task.isCancelled else { return }
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            let code = (error as? APIClientError)?.code
            if ["invalid_session", "unauthenticated"].contains(code ?? "") {
                await signOut()
                toast = error.localizedDescription
            } else if ["membership_required", "store_access_denied", "account_inactive", "account_suspended", "permission_denied"].contains(code ?? "") {
                clearWorkspace()
                phase = .noAccess(error.localizedDescription)
            } else if retainingWorkspace {
                toast = "Couldn’t refresh. Your current workspace and unfinished work are still here."
            } else {
                phase = .failed(error.localizedDescription)
            }
        }
    }

    func refreshWorkspaceOnActivation() async {
        guard phase == .ready, !activationRefreshInProgress, workspaceLoadTask == nil else { return }
        if let lastWorkspaceLoadAt, Date().timeIntervalSince(lastWorkspaceLoadAt) < 60 { return }
        activationRefreshInProgress = true
        defer { activationRefreshInProgress = false }
        await loadWorkspace(storeId: selectedStoreId, quiet: true)
    }

    func selectStore(_ id: String) async {
        guard id != selectedStoreId else { return }
        await loadWorkspace(storeId: id)
    }

    func signOut() async {
        authenticationGeneration = UUID()
        invalidateWorkspaceLoad()
        clearWorkspace()
        phase = .signedOut
        await api.signOut()
    }

    private func invalidateWorkspaceLoad() {
        workspaceRequestID = UUID()
        workspaceLoadTask?.cancel()
        workspaceLoadTask = nil
    }

    private func clearWorkspace() {
        sortedInventory = []
        workspace = nil
        selectedStoreId = ""
        lastWorkspaceLoadAt = nil
        assistantChats = []
        onDeviceAssistant.reset()
        mobilePreferences = MobilePreferences()
    }

    func submitSpotCheck(_ lines: [SpotCheckLine]) async throws {
        try await perform("Spot check saved") {
            try await api.submitSpotCheck(storeId: selectedStoreId, lines: lines)
        }
    }

    func previewRestock(_ lines: [RestockLine]) async throws -> RestockResult {
        try await api.restock(storeId: selectedStoreId, lines: lines, commit: false)
    }

    func commitRestock(_ lines: [RestockLine]) async throws {
        try await perform("Restock completed") {
            _ = try await api.restock(storeId: selectedStoreId, lines: lines, commit: true)
        }
    }

    func recordWaste(_ line: WasteLine) async throws {
        try await perform("Waste recorded") {
            try await api.recordWaste(storeId: selectedStoreId, lines: [line])
        }
    }

    func transitionOrder(_ order: OrderDraft, action: String, reason: String? = nil, sentMethod: String? = nil) async throws {
        let generation = authenticationGeneration
        try await perform("Order updated") {
            let result = try await api.transitionOrder(id: order.id, storeId: order.storeId, action: action, reason: reason, sentMethod: sentMethod)
            guard authenticationGeneration == generation, selectedStoreId == order.storeId,
                  result.orderId == order.id, let current = workspace,
                  let index = current.orders.firstIndex(where: { $0.id == result.orderId }) else { return }
            var orders = current.orders
            orders[index].status = result.status
            workspace = WorkspaceBootstrap(
                session: current.session, organization: current.organization, stores: current.stores,
                selectedStoreId: current.selectedStoreId, dashboard: current.dashboard,
                inventory: current.inventory, batches: current.batches, orders: orders,
                healthChecks: current.healthChecks, notifications: current.notifications,
                today: current.today, preferences: current.preferences, capabilities: current.capabilities
            )
        }
    }

    func recommendOrder(_ order: OrderDraft) async throws -> MobileOrderRecommendation {
        try await api.recommendOrder(storeId: order.storeId, vendorId: order.vendorId)
    }

    func loadAssistantChats() async {
        guard MobileFeatures.assistantEnabled else { return }
        let generation = authenticationGeneration
        do {
            let chats = try await api.assistantChats()
            guard authenticationGeneration == generation else { return }
            assistantChats = chats
        } catch {
            if authenticationGeneration == generation { toast = "Chat history could not sync" }
        }
    }

    func askAssistant(chatId: String?, text: String) async throws -> String {
        guard MobileFeatures.assistantEnabled else {
            throw APIClientError.server("feature_unavailable", "Assistant is currently unavailable.")
        }
        let generation = authenticationGeneration
        let timestamp = ISO8601DateFormatter().string(from: Date())
        let index = chatId.flatMap { id in assistantChats.firstIndex(where: { $0.id == id }) }
        var chat = index.map { assistantChats[$0] } ?? AssistantChat(id: UUID().uuidString.lowercased(), title: String(text.prefix(54)), createdAt: timestamp, updatedAt: timestamp, messages: [])
        chat.messages.append(AssistantMessage(id: UUID().uuidString.lowercased(), role: "user", text: text, createdAt: timestamp))
        chat.updatedAt = timestamp
        if let index { assistantChats[index] = chat } else { assistantChats.insert(chat, at: 0) }
        try await api.saveAssistantChat(chat)
        guard authenticationGeneration == generation else { throw CancellationError() }
        let answer = try await onDeviceAssistant.answer(question: text, history: Array(chat.messages.dropLast().suffix(8)))
        guard authenticationGeneration == generation else { throw CancellationError() }
        let answeredAt = ISO8601DateFormatter().string(from: Date())
        chat.messages.append(AssistantMessage(id: UUID().uuidString.lowercased(), role: "assistant", text: answer, createdAt: answeredAt))
        chat.updatedAt = answeredAt
        if let savedIndex = assistantChats.firstIndex(where: { $0.id == chat.id }) { assistantChats[savedIndex] = chat }
        try await api.saveAssistantChat(chat)
        return chat.id
    }

    func deleteAssistantChat(_ chat: AssistantChat) async {
        guard MobileFeatures.assistantEnabled else { return }
        assistantChats.removeAll { $0.id == chat.id }
        try? await api.deleteAssistantChat(chat.id)
    }

    func readNotifications(_ ids: [String]) async {
        guard !ids.isEmpty else { return }
        let generation = authenticationGeneration
        try? await api.markNotificationsRead(ids: ids)
        guard authenticationGeneration == generation else { return }
        await loadWorkspace(storeId: selectedStoreId, quiet: true)
    }

    func updateWorkShortcut(_ shortcut: WorkShortcut) async {
        guard shortcut != .work, canUseWorkShortcut(shortcut), shortcut != mobilePreferences.workShortcut else { return }
        let generation = authenticationGeneration
        mobilePreferences = MobilePreferences(workShortcut: shortcut, theme: mobilePreferences.theme, savedThemes: mobilePreferences.savedThemes)
        saveLocalPreferences()
        isWorking = true
        defer { isWorking = false }
        do {
            let preferences = try await api.updatePreferences(workShortcut: shortcut)
            guard authenticationGeneration == generation else { return }
            mobilePreferences = preferences
            saveLocalPreferences()
            toast = "Quick work now opens \(shortcut.title)"
        } catch let error as APIClientError where error.code == "mobile_preferences_unavailable" || error.code == "http_404" {
            guard authenticationGeneration == generation else { return }
            toast = "Shortcut saved on this iPhone"
        } catch {
            guard authenticationGeneration == generation else { return }
            toast = "Shortcut saved on this iPhone; account sync is unavailable"
        }
    }

    private func canUseWorkShortcut(_ shortcut: WorkShortcut) -> Bool {
        switch shortcut {
        case .work:
            hasWorkAccess
        case .assistant:
            MobileFeatures.assistantEnabled
        case .inventory:
            canViewInventory
        case .spotCheck, .restock, .receiving, .waste, .transfer, .portion:
            canUpdateInventory
        case .orders:
            canViewOrders
        case .healthChecks:
            canViewHealthChecks
        case .insights:
            canViewInsights
        }
    }

    func updateTheme(_ theme: MobileTheme) async {
        let generation = authenticationGeneration
        mobilePreferences = MobilePreferences(workShortcut: workShortcut, theme: theme, savedThemes: mobilePreferences.savedThemes)
        saveLocalPreferences()
        isWorking = true
        defer { isWorking = false }
        do {
            let preferences = try await api.updatePreferences(theme: theme)
            guard authenticationGeneration == generation else { return }
            mobilePreferences = preferences
            saveLocalPreferences()
            toast = "Theme applied across InvenTracker"
        } catch let error as APIClientError where error.code == "mobile_preferences_unavailable" || error.code == "http_404" {
            guard authenticationGeneration == generation else { return }
            toast = "Theme applied on this iPhone"
        } catch {
            guard authenticationGeneration == generation else { return }
            toast = "Theme applied on this iPhone; account sync is unavailable"
        }
    }

    func createTheme(_ theme: MobileTheme) async -> Bool {
        let generation = authenticationGeneration
        let name = theme.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty else {
            toast = "Give the new theme a name first."
            return false
        }

        var nextSavedThemes = mobilePreferences.savedThemes.filter {
            $0.name?.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(name) != .orderedSame
        }
        nextSavedThemes.append(theme)

        mobilePreferences = MobilePreferences(workShortcut: workShortcut, theme: theme, savedThemes: nextSavedThemes)
        saveLocalPreferences()

        isWorking = true
        defer { isWorking = false }
        do {
            let preferences = try await api.updatePreferences(theme: theme, savedThemes: nextSavedThemes)
            guard authenticationGeneration == generation else { return false }
            mobilePreferences = preferences
            saveLocalPreferences()
            toast = "\(name) saved across InvenTracker"
            return true
        } catch let error as APIClientError where error.code == "mobile_preferences_unavailable" || error.code == "http_404" {
            guard authenticationGeneration == generation else { return false }
            toast = "\(name) saved on this iPhone"
            return true
        } catch {
            guard authenticationGeneration == generation else { return false }
            toast = "\(name) saved on this iPhone; account sync is unavailable"
            return true
        }
    }

    func receive(_ line: ReceivingLine) async throws {
        try await perform("Receiving saved") {
            try await api.receive(storeId: selectedStoreId, lines: [line])
        }
    }

    func transfer(_ line: TransferLine) async throws {
        try await perform("Transfer saved") {
            _ = try await api.transfer(storeId: selectedStoreId, line: line)
        }
    }

    func portion(_ request: PortionRequest) async throws -> PortionResult {
        var result: PortionResult!
        try await perform("Portions saved") {
            result = try await api.portion(storeId: selectedStoreId, request: request)
        }
        return result
    }

    func loadInsights() async throws -> MobileInsights {
        try await api.insights(storeId: selectedStoreId)
    }

    private func perform(_ confirmation: String, operation: () async throws -> Void) async throws {
        guard !isWorking, phase == .ready else {
            throw APIClientError.server("operation_in_progress", "Wait for the current task to finish.")
        }
        let generation = authenticationGeneration
        let storeId = selectedStoreId
        isWorking = true
        defer { isWorking = false }
        try await operation()
        guard authenticationGeneration == generation, selectedStoreId == storeId, phase == .ready else { return }
        toast = confirmation
        await loadWorkspace(storeId: storeId, quiet: true)
    }

    private func loadLocalPreferences() -> MobilePreferences? {
        guard let data = UserDefaults.standard.data(forKey: localPreferencesKey) else { return nil }
        return try? JSONDecoder().decode(MobilePreferences.self, from: data)
    }

    private func saveLocalPreferences() {
        guard let data = try? JSONEncoder().encode(mobilePreferences) else { return }
        UserDefaults.standard.set(data, forKey: localPreferencesKey)
    }
}
