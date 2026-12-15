import SwiftUI

struct WorkspaceView: View {
    enum Tab: Hashable { case home, today, inventory, shortcut, account }
    @EnvironmentObject private var session: AppSession
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var guide = GuidedTourController()
    @State private var tab: Tab = .home
    @State private var customizingHome = false
    @State private var editingBeforeTour = false
    @State private var workPath = NavigationPath()
    @State private var guidedItem: InventoryItem?
    @State private var tourItem: InventoryItem?
    @State private var showShortcutSettings = false
    @State private var tourSteps: [GuideStep] = []

    private var tourKey: String {
        let identity = [session.workspace?.session.uid ?? "", session.workspace?.session.orgId ?? ""]
        let encoded = (try? JSONEncoder().encode(identity)) ?? Data()
        return "inventraker.welcome-tour.v2." + encoded.base64EncodedString()
    }

    var body: some View {
        ZStack {
            workspaceTabs
                .allowsHitTesting(guide.step == nil)
                .accessibilityHidden(guide.step != nil)
            if guide.step != nil {
                GuidedTourOverlay(guide: guide, steps: tourSteps, next: nextTourStep, back: previousTourStep, finish: finishTour)
            }
        }
        .environment(\.guidedTour, guide)
        .task(id: tourKey) { if !UserDefaults.standard.bool(forKey: tourKey) { startTour() } }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task { await session.refreshWorkspaceOnActivation() }
        }
    }

    private var workspaceTabs: some View {
        TabView(selection: $tab) {
            NavigationStack(path: $workPath) {
                HomeView(selectedTab: $tab, openWorkModule: openWorkModule, customizingHome: $customizingHome, isDashboardVisible: tab == .home && workPath.isEmpty && guide.step == nil)
                    .navigationDestination(for: WorkShortcut.self) { WorkShortcutHostView(shortcut: $0) }
            }
            .tag(Tab.home).tabItem { Label("Home", systemImage: "house.fill") }
            NavigationStack { TodayView(openIssue: openWorkModule) }
                .tag(Tab.today).tabItem { Label("Today", systemImage: "checkmark.circle.fill") }
            if session.canViewInventory {
                NavigationStack {
                    InventoryView()
                        .navigationDestination(item: $guidedItem) { item in InventoryDetailView(item: item, guideStep: guide.step) }
                }
                .tag(Tab.inventory).tabItem { Label("Inventory", systemImage: "shippingbox.fill") }
            }
            if session.hasWorkAccess {
                NavigationStack { WorkShortcutHostView(shortcut: session.workShortcut) }
                    .tag(Tab.shortcut).tabItem { Label(session.workShortcut.tabTitle, systemImage: session.workShortcut.icon) }
            }
            NavigationStack {
                AccountView(customizeHome: {
                    workPath = NavigationPath(); tab = .home; customizingHome = true
                }, showTour: startTour, guideStep: guide.step)
                .navigationDestination(isPresented: $showShortcutSettings) { WorkTabSettingsView() }
            }
            .tag(Tab.account).tabItem { Label("Account", systemImage: "person.crop.circle.fill") }
        }
        .toolbarBackground(session.theme.panelStrongColor, for: .tabBar)
        .toolbarBackground(.visible, for: .tabBar)
        .onChange(of: session.canViewInventory) { _, allowed in if !allowed && tab == .inventory { tab = .home } }
        .onChange(of: session.hasWorkAccess) { _, allowed in if !allowed && tab == .shortcut { tab = .home } }
    }

    private func startTour() {
        editingBeforeTour = customizingHome
        tourItem = session.sortedInventory.first
        tourSteps = GuideStep.allCases.filter { step in
            switch step {
            case .customizeEntry, .widgets: AppConfig.workspaceLayoutV2Enabled
            case .inventory: session.canViewInventory
            case .addInventory: session.canViewInventory && session.canUpdateInventory
            case .itemStock, .itemDetails: session.canViewInventory && tourItem != nil
            case .toolsEntry: session.hasWorkAccess && session.workShortcut != .work
            case .shortcut, .tools, .shortcutSettings: session.hasWorkAccess
            case .home, .today: true
            }
        }
        if let first = tourSteps.first { selectTourStep(first) }
    }
    private func selectTourStep(_ step: GuideStep) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
        customizingHome = step == .widgets
        showShortcutSettings = step == .shortcutSettings
        guidedItem = (step == .itemStock || step == .itemDetails) ? tourItem : nil
        workPath = NavigationPath()
        switch step {
        case .customizeEntry, .shortcutSettings: tab = .account
        case .home, .widgets: tab = .home
        case .today: tab = .today
        case .inventory, .addInventory, .itemStock, .itemDetails: tab = .inventory
        case .shortcut, .toolsEntry: tab = .shortcut
        case .tools: tab = .home; workPath.append(WorkShortcut.work)
        }
        guide.step = step
        }
    }
    private func nextTourStep() {
        guard let step = guide.step, let index = tourSteps.firstIndex(of: step) else { return }
        if index + 1 == tourSteps.count { finishTour() }
        else { selectTourStep(tourSteps[index + 1]) }
    }
    private func previousTourStep() {
        guard let step = guide.step, let index = tourSteps.firstIndex(of: step), index > 0 else { return }
        selectTourStep(tourSteps[index - 1])
    }
    private func finishTour() {
        UserDefaults.standard.set(true, forKey: tourKey)
        guide.step = nil
        customizingHome = editingBeforeTour
        guidedItem = nil; showShortcutSettings = false; workPath = NavigationPath(); tab = .home
    }
    private func openWorkModule(_ module: WorkShortcut) {
        guard module == .work || session.availableWorkShortcuts.contains(module) else { return }
        workPath = NavigationPath(); tab = .home
        Task { @MainActor in await Task.yield(); workPath.append(module) }
    }
}
