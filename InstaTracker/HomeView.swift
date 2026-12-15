import SwiftUI
import SwiftData

/// Home screen with modular sections and quick insights.
/// Users can customize section order.
struct HomeView: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var session: AccountSessionStore
    @Environment(\.colorScheme) private var colorScheme
    @Query private var items: [InventoryItem]
    @Query private var productionProducts: [ProductionProduct]
    @Query private var todos: [ToDoItem]
    @StateObject private var settings = AppSettings.shared
    @StateObject private var notificationFeed = RealtimeNotificationFeedService.shared
    
    @State private var sectionOrder: [HomeSection] = []
    @State private var showingSectionEditor = false
    @State private var showingNotifications = false
    @State private var dismissedNotificationIDs: Set<String> = []
    @State private var lastNotificationFeedSignature = ""
    @State private var hidesTopBar = false
    @State private var inventoryDashboard = HomeInventoryDashboardSnapshot.empty

    private var editableVisibleSectionOrder: [HomeSection] {
        sectionOrder.filter { session.canView($0.appModule) }
    }

    private var resolvedPrimaryAction: HomeSection {
        let preferred = settings.primaryQuickAction
        if session.canView(preferred.appModule) {
            return preferred
        }
        if let fallback = editableVisibleSectionOrder.first {
            return fallback
        }
        return .inventory
    }

    private var tileSectionOrder: [HomeSection] {
        editableVisibleSectionOrder.filter { $0 != resolvedPrimaryAction }
    }

    private var activeOrganizationId: String {
        session.activeOrganizationId ?? "local-default"
    }

    private var scopedItems: [InventoryItem] {
        let storeId = settings.normalizedActiveStoreID
        return items.filter {
            $0.organizationId == activeOrganizationId &&
            $0.belongsToStore(storeId)
        }
    }

    private var scopedTodos: [ToDoItem] {
        let storeId = settings.normalizedActiveStoreID
        return todos.filter {
            $0.organizationId == activeOrganizationId &&
            $0.belongsToStore(storeId)
        }
    }

    private var scopedProductionProducts: [ProductionProduct] {
        let storeId = settings.normalizedActiveStoreID
        return productionProducts.filter {
            $0.organizationId == activeOrganizationId &&
            $0.belongsToStore(storeId)
        }
    }

    private var dashboardSnapshot: HomeDashboardSnapshot {
        let now = Date()
        let todos = scopedTodos
        let productionProducts = scopedProductionProducts
        let incompleteTodoCount = todos.filter { !$0.isCompleted }.count

        return HomeDashboardSnapshot(
            stockedItemCount: inventoryDashboard.stockedItemCount,
            activeProductCount: productionProducts.filter(\.isActive).count,
            prepackagedItemCount: inventoryDashboard.prepackagedItemCount,
            expiringSoonCount: inventoryDashboard.expiringSoonCount,
            needsOrderingCount: inventoryDashboard.needsOrderingCount,
            incompleteTodoCount: incompleteTodoCount,
            notifications: inventoryDashboard.notifications + buildTodoNotifications(now: now, scopedTodos: todos)
        )
    }

    private func allHomeNotifications(for snapshot: HomeDashboardSnapshot) -> [HomeNotification] {
        var notifications = snapshot.notifications
        notifications.append(contentsOf: buildRemoteNotifications())
        let sorted = notifications.sorted(by: { $0.createdAt > $1.createdAt })
        return Array(sorted.prefix(30))
    }

    private func buildRemoteNotifications() -> [HomeNotification] {
        notificationFeed.notifications.compactMap { entry in
            let scheduledLabel: String = {
                guard entry.isScheduled, let scheduledFor = entry.scheduledFor else { return entry.body }
                let prefix = entry.status == "queued" || entry.status == "scheduled" ? "Scheduled" : "Sent"
                return "\(prefix) for \(scheduledFor.formatted(date: .abbreviated, time: .shortened))"
            }()
            return HomeNotification(
                id: "remote-\(entry.id)",
                title: entry.title,
                subtitle: entry.isScheduled ? scheduledLabel : entry.body,
                icon: "bell.badge.fill",
                tint: settings.accentColor,
                createdAt: entry.createdAt,
                action: entry.canRemove ? .remove : .dismiss
            )
        }
    }

    private func buildTodoNotifications(now: Date, scopedTodos: [ToDoItem]) -> [HomeNotification] {
        Array(scopedTodos
            .filter { !$0.isCompleted }
            .sorted(by: { $0.date < $1.date })
            .prefix(8)
            .map { task in
                HomeNotification(
                    id: "todo-\(task.id.uuidString)",
                    title: task.title,
                    subtitle: task.date.formatted(date: .abbreviated, time: .shortened),
                    icon: "checklist",
                    tint: settings.accentColor,
                    createdAt: task.date,
                    action: .dismiss
                )
            })
    }

    private func visibleNotifications(from notifications: [HomeNotification]) -> [HomeNotification] {
        notifications.filter { !dismissedNotificationIDs.contains($0.id) }
    }

    private func notificationBadgeCount(visibleNotifications: [HomeNotification]) -> Int {
        if notificationFeed.unreadCount > 0 {
            return min(notificationFeed.unreadCount, 999)
        }
        return min(visibleNotifications.count, 999)
    }

    private var appHeaderStyle: AppHeaderStyle {
        settings.organizationBranding.enabled ? settings.organizationBranding.appHeaderStyle : .iconName
    }

    private var moduleIconStyle: ModuleIconStyle {
        settings.organizationBranding.enabled ? settings.organizationBranding.moduleIconStyle : .rounded
    }

    private var resolvedBrandLogoURL: URL? {
        let value = settings.effectiveBrandLogoURL(for: colorScheme)
        guard !value.isEmpty, let url = URL(string: value) else { return nil }
        return url
    }
    
    var body: some View {
        let snapshot = dashboardSnapshot
        let visibleNotifications = visibleNotifications(from: allHomeNotifications(for: snapshot))

        ScrollView {
            GeometryReader { proxy in
                Color.clear.preference(
                    key: HomeScrollOffsetKey.self,
                    value: proxy.frame(in: .named("home-scroll")).minY
                )
            }
            .frame(height: 0)

                VStack(spacing: 16) {
                    if settings.organizationBranding.enabled,
                       appHeaderStyle != .iconOnly,
                       let logoURL = resolvedBrandLogoURL {
                        HStack {
                            AsyncImage(url: logoURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image
                                        .resizable()
                                        .scaledToFit()
                                case .failure:
                                    Text(settings.brandedAppName)
                                        .font(.title3.weight(.semibold))
                                        .lineLimit(1)
                                default:
                                    ProgressView()
                                        .controlSize(.small)
                                }
                            }
                            .frame(maxWidth: 220, maxHeight: 54, alignment: .leading)
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else if appHeaderStyle != .iconOnly {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(settings.brandedAppName)
                                    .font(.headline.weight(.semibold))
                                Text("Store operations")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    if settings.organizationBranding.enabled,
                       let welcomeMessage = settings.organizationBranding.welcomeMessage?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                       !welcomeMessage.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Welcome")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(welcomeMessage)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(.secondarySystemGroupedBackground))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(.white.opacity(0.15), lineWidth: 1)
                        )
                    }
                    ContextTipCard(context: .home, accentColor: settings.accentColor)
                    ForEach(tileSectionOrder, id: \.self) { section in
                        HomeSectionCard(
                            section: section,
                            snapshot: snapshot,
                            accentColor: settings.accentColor,
                            moduleIconStyle: moduleIconStyle
                        )
                    }
                }
                .padding()
                .padding(.bottom, 100)
            }
            .coordinateSpace(name: "home-scroll")
            .background(Color(.systemGroupedBackground))
            .navigationTitle(appHeaderStyle == .iconOnly ? "" : settings.brandedAppName)
            .navigationBarTitleDisplayMode(appHeaderStyle == .iconOnly ? .inline : .large)
            .toolbar(hidesTopBar ? .hidden : .visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showingNotifications = true
                    } label: {
                        NotificationBellButton(
                            count: notificationBadgeCount(visibleNotifications: visibleNotifications),
                            tint: settings.accentColor
                        )
                    }
                    .accessibilityLabel("Notifications")
                }

                if session.canPerform(.manageSettings) {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button(action: { showingSectionEditor = true }) {
                            Image(systemName: "rectangle.3.group.bubble.left.fill")
                                .foregroundStyle(settings.accentColor)
                        }
                        .accessibilityLabel("Rearrange Sections")
                    }
                }

                if appHeaderStyle == .iconOnly {
                    ToolbarItem(placement: .principal) {
                        if let logoURL = resolvedBrandLogoURL {
                            AsyncImage(url: logoURL) { phase in
                                switch phase {
                                case .success(let image):
                                    image
                                        .resizable()
                                        .scaledToFit()
                                        .frame(height: 26)
                                case .failure:
                                    Text(settings.brandedAppName)
                                        .font(.headline.weight(.semibold))
                                        .lineLimit(1)
                                default:
                                    ProgressView()
                                        .controlSize(.small)
                                }
                            }
                        } else {
                            Text(settings.brandedAppName)
                                .font(.headline.weight(.semibold))
                                .lineLimit(1)
                        }
                    }
                }
            }
            .onPreferenceChange(HomeScrollOffsetKey.self) { value in
                let shouldHide = value < -64
                if shouldHide != hidesTopBar {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        hidesTopBar = shouldHide
                    }
                }
            }
            .sheet(isPresented: $showingSectionEditor) {
                SectionOrderEditorView(
                    order: editableVisibleSectionOrder,
                    primaryAction: settings.primaryQuickAction,
                    accentColor: settings.accentColor
                ) { newOrder, primaryAction in
                    let hidden = HomeSection.allCases.filter { !session.canView($0.appModule) }
                    sectionOrder = newOrder + hidden
                    settings.homeSectionOrder = sectionOrder
                    settings.primaryQuickAction = primaryAction
                    UserPreferenceSyncService.shared.syncAppearancePreference(
                        settings: settings,
                        user: session.firebaseUser
                    )
                }
            }
            .sheet(isPresented: $showingNotifications) {
                NavigationStack {
                    HomeNotificationsView(
                        notifications: visibleNotifications,
                        accentColor: settings.accentColor,
                        onDismiss: dismissNotification,
                        onRemove: removeNotification,
                        onClearAll: clearAllNotifications
                    )
                }
            }
            .onAppear {
                if sectionOrder.isEmpty {
                    sectionOrder = settings.homeSectionOrder
                }
                refreshInventoryDashboard()
                loadDismissedNotifications()
                startNotificationFeedIfNeeded()
            }
            .onChange(of: session.activeOrganizationId) { _, _ in
                refreshInventoryDashboard()
                loadDismissedNotifications()
                startNotificationFeedIfNeeded()
            }
            .onChange(of: settings.normalizedActiveStoreID) { _, _ in
                refreshInventoryDashboard()
                loadDismissedNotifications()
                startNotificationFeedIfNeeded()
            }
            .onChange(of: settings.expirationNotificationDays) { _, _ in
                refreshInventoryDashboard()
            }
            .onChange(of: session.firebaseUser?.id) { _, _ in
                loadDismissedNotifications()
                startNotificationFeedIfNeeded()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active {
                    refreshInventoryDashboard()
                }
            }
            .onChange(of: session.activeMembership?.role) { _, _ in
                startNotificationFeedIfNeeded()
            }
            .onChange(of: showingNotifications) { _, showing in
                if showing {
                    notificationFeed.markAllRead()
                }
            }
    }

    private func refreshInventoryDashboard() {
        let now = Date()
        inventoryDashboard = HomeInventoryDashboardSnapshot(items: scopedItems, now: now, expirationNotificationDays: settings.expirationNotificationDays)
    }

    private var dismissedNotificationStorageKey: String {
        let userID = session.firebaseUser?.id ?? "anonymous"
        let storeID = settings.normalizedActiveStoreID.isEmpty ? "no-store" : settings.normalizedActiveStoreID
        return "home_notifications_hidden_\(activeOrganizationId)_\(storeID)_\(userID)"
    }

    private func loadDismissedNotifications() {
        let stored = UserDefaults.standard.stringArray(forKey: dismissedNotificationStorageKey) ?? []
        dismissedNotificationIDs = Set(stored)
    }

    private func persistDismissedNotifications() {
        UserDefaults.standard.set(Array(dismissedNotificationIDs), forKey: dismissedNotificationStorageKey)
    }

    private func dismissNotification(_ notification: HomeNotification) {
        dismissedNotificationIDs.insert(notification.id)
        persistDismissedNotifications()
        if let remoteID = notification.remoteNotificationID {
            notificationFeed.dismiss(notificationID: remoteID)
        }
    }

    private func removeNotification(_ notification: HomeNotification) {
        dismissedNotificationIDs.insert(notification.id)
        persistDismissedNotifications()
        guard let remoteID = notification.remoteNotificationID else { return }
        Task {
            await notificationFeed.remove(notificationID: remoteID)
        }
    }

    private func clearAllNotifications() {
        let notifications = visibleNotifications(from: allHomeNotifications(for: dashboardSnapshot))
        guard !notifications.isEmpty else { return }
        var remoteIDs: [String] = []
        for notification in notifications {
            dismissedNotificationIDs.insert(notification.id)
            if let remoteID = notification.remoteNotificationID {
                remoteIDs.append(remoteID)
            }
        }
        for remoteID in remoteIDs {
            notificationFeed.dismiss(notificationID: remoteID)
        }
        notificationFeed.markAllRead()
        persistDismissedNotifications()
    }

    private func startNotificationFeedIfNeeded() {
        let org = session.activeOrganizationId ?? ""
        let store = settings.normalizedActiveStoreID
        let uid = session.firebaseUser?.id ?? ""
        let role = session.activeMembership?.role ?? .viewer
        let roleTitle = session.activeMembership?.jobTitle ?? ""
        let signature = "\(org)|\(store)|\(uid)|\(role.rawValue)|\(roleTitle)"
        if signature == lastNotificationFeedSignature {
            return
        }
        lastNotificationFeedSignature = signature
        notificationFeed.start(
            organizationId: session.activeOrganizationId,
            storeId: settings.normalizedActiveStoreID,
            user: session.firebaseUser,
            role: role,
            roleTitle: session.activeMembership?.jobTitle
        )
    }
}

private struct HomeScrollOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

private struct HomeInventoryDashboardSnapshot {
    let stockedItemCount: Int
    let prepackagedItemCount: Int
    let expiringSoonCount: Int
    let needsOrderingCount: Int
    let notifications: [HomeNotification]

    static let empty = HomeInventoryDashboardSnapshot(
        stockedItemCount: 0,
        prepackagedItemCount: 0,
        expiringSoonCount: 0,
        needsOrderingCount: 0,
        notifications: []
    )

    init(
        stockedItemCount: Int,
        prepackagedItemCount: Int,
        expiringSoonCount: Int,
        needsOrderingCount: Int,
        notifications: [HomeNotification]
    ) {
        self.stockedItemCount = stockedItemCount
        self.prepackagedItemCount = prepackagedItemCount
        self.expiringSoonCount = expiringSoonCount
        self.needsOrderingCount = needsOrderingCount
        self.notifications = notifications
    }

    init(items: [InventoryItem], now: Date, expirationNotificationDays: Int) {
        let calendar = Calendar.current
        let activeItems = items.filter { !$0.isArchived }
        let stockedItems = activeItems.filter { !$0.batches.isEmpty && $0.totalQuantity > 0 }
        var expiringSoonCount = 0
        var needsOrderingCount = 0
        var notifications: [HomeNotification] = []

        for item in stockedItems {
            if item.totalQuantity < item.minimumQuantity {
                needsOrderingCount += 1
                notifications.append(
                    HomeNotification(
                        id: "low-\(item.id.uuidString)",
                        title: "Low stock: \(item.name)",
                        subtitle: "\(item.totalQuantity.formattedQuantity()) / min \(item.minimumQuantity.formattedQuantity()) \(item.unit.rawValue)",
                        icon: "exclamationmark.triangle.fill",
                        tint: .red,
                        createdAt: now,
                        action: .dismiss
                    )
                )
            }

            var earliestDashboardExpiration: Date?
            var soonestNotificationBatch: Batch?
            for batch in item.batches {
                let days = calendar.dateComponents([.day], from: now, to: batch.expirationDate).day ?? 999
                guard days >= 0 else { continue }
                if days <= 7,
                   earliestDashboardExpiration == nil || batch.expirationDate < earliestDashboardExpiration! {
                    earliestDashboardExpiration = batch.expirationDate
                }
                if days <= expirationNotificationDays,
                   soonestNotificationBatch == nil || batch.expirationDate < soonestNotificationBatch!.expirationDate {
                    soonestNotificationBatch = batch
                }
            }

            if earliestDashboardExpiration != nil {
                expiringSoonCount += 1
            }

            if let soonestNotificationBatch {
                let days = calendar.dateComponents([.day], from: now, to: soonestNotificationBatch.expirationDate).day ?? 0
                notifications.append(
                    HomeNotification(
                        id: "exp-\(item.id.uuidString)-\(soonestNotificationBatch.expirationDate.timeIntervalSince1970)",
                        title: "\(item.name) expiring soon",
                        subtitle: "Expires in \(days) day(s) • \(soonestNotificationBatch.quantity.formattedQuantity()) \(item.unit.rawValue)",
                        icon: "clock.badge.exclamationmark",
                        tint: .orange,
                        createdAt: now,
                        action: .dismiss
                    )
                )
            }
        }

        self.stockedItemCount = stockedItems.count
        self.prepackagedItemCount = activeItems.filter(\.isPrepackaged).count
        self.expiringSoonCount = expiringSoonCount
        self.needsOrderingCount = needsOrderingCount
        self.notifications = notifications
    }
}

private struct HomeDashboardSnapshot {
    let stockedItemCount: Int
    let activeProductCount: Int
    let prepackagedItemCount: Int
    let expiringSoonCount: Int
    let needsOrderingCount: Int
    let incompleteTodoCount: Int
    let notifications: [HomeNotification]
}

/// Individual section card on home screen
/// Shows icon, title, and quick insight
private struct HomeSectionCard: View {
    let section: HomeSection
    fileprivate let snapshot: HomeDashboardSnapshot
    let accentColor: Color
    let moduleIconStyle: ModuleIconStyle
    
    var body: some View {
        NavigationLink(destination: destinationView) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Image(systemName: section.iconName)
                        .font(.system(size: 28))
                        .foregroundStyle(accentColor.gradient)
                        .frame(width: 50, height: 50)
                        .background(
                            accentColor.opacity(0.1),
                            in: RoundedRectangle(
                                cornerRadius: moduleIconStyle == .square ? 8 : 12,
                                style: .continuous
                            )
                        )
                    
                    VStack(alignment: .leading, spacing: 4) {
                        Text(section.rawValue)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        
                        Text(insightText)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    
                    Spacer()
                    
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding()
            .background(
                .regularMaterial,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.white.opacity(0.2), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.05), radius: 10, y: 5)
        }
        .buttonStyle(.plain)
    }
    
    var insightText: String {
        switch section {
        case .inventory:
            return "\(snapshot.stockedItemCount) active items"
        case .production:
            return snapshot.activeProductCount == 0 ? "Set up production items" : "\(snapshot.activeProductCount) products planned"
        case .chopUp:
            return "\(snapshot.prepackagedItemCount) prepackaged items ready"
            
        case .spotCheck:
            return "Quick inventory count + expiry check"
        case .restock:
            return "Count floor stock and refill from back stock"

        case .healthChecks:
            return "Assigned quality + safety questionnaires"
            
        case .expiration:
            return "\(snapshot.expiringSoonCount) items expiring soon"
            
        case .waste:
            return "Track waste & spoilage"
            
        case .orders:
            return snapshot.needsOrderingCount == 0 ? "Stock levels good" : "\(snapshot.needsOrderingCount) items need ordering"
            
        case .toDo:
            return "\(snapshot.incompleteTodoCount) tasks pending"
            
        case .received:
            return "Log incoming deliveries"

        case .transfers:
            return "Move product between departments"
            
        case .insights:
            return "Analytics, waste trends, and stock health"
        }
    }
    
    @ViewBuilder
    var destinationView: some View {
        switch section {
        case .inventory:
            InventoryListView()
        case .production:
            ProductionView()
        case .chopUp:
            ChopUpView()
        case .spotCheck:
            SpotCheckView()
        case .restock:
            RestockView()
        case .healthChecks:
            HealthChecksView()
        case .expiration:
            ExpirationView()
        case .waste:
            WasteView()
        case .orders:
            OrdersView()
        case .toDo:
            ToDoView()
        case .received:
            ReceivedView()
        case .transfers:
            TransfersView()
        case .insights:
            InsightsView()
        }
    }
}

struct SectionOrderEditorView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var workingOrder: [HomeSection]
    @State private var primaryAction: HomeSection
    let accentColor: Color
    let onSave: ([HomeSection], HomeSection) -> Void
    
    init(
        order: [HomeSection],
        primaryAction: HomeSection,
        accentColor: Color,
        onSave: @escaping ([HomeSection], HomeSection) -> Void
    ) {
        _workingOrder = State(initialValue: order)
        _primaryAction = State(initialValue: order.contains(primaryAction) ? primaryAction : (order.first ?? .inventory))
        self.accentColor = accentColor
        self.onSave = onSave
    }
    
    var body: some View {
        NavigationStack {
            List {
                ForEach(workingOrder) { section in
                    HStack {
                        Image(systemName: section.iconName)
                            .foregroundStyle(accentColor)
                        Text(section.rawValue)
                        Spacer()
                        Button {
                            primaryAction = section
                        } label: {
                            Image(systemName: primaryAction == section ? "star.fill" : "star")
                                .foregroundStyle(primaryAction == section ? accentColor : .secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Set quick action to \(section.rawValue)")
                    }
                }
                .onMove(perform: move)
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Rearrange Sections")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        let resolvedPrimary = workingOrder.contains(primaryAction)
                            ? primaryAction
                            : (workingOrder.first ?? .inventory)
                        onSave(workingOrder, resolvedPrimary)
                        dismiss()
                    }
                    .foregroundStyle(accentColor)
                }
            }
        }
    }
    
    private func move(from source: IndexSet, to destination: Int) {
        workingOrder.move(fromOffsets: source, toOffset: destination)
    }
}

private struct HomeNotification: Identifiable {
    enum Action {
        case dismiss
        case remove
    }

    let id: String
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let createdAt: Date
    let action: Action

    var remoteNotificationID: String? {
        guard id.hasPrefix("remote-") else { return nil }
        return String(id.dropFirst("remote-".count))
    }
}

private struct HomeNotificationsView: View {
    @Environment(\.dismiss) private var dismiss
    let notifications: [HomeNotification]
    let accentColor: Color
    let onDismiss: (HomeNotification) -> Void
    let onRemove: (HomeNotification) -> Void
    let onClearAll: () -> Void

    var body: some View {
        List {
            if notifications.isEmpty {
                Text("No new notifications.")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(notifications) { notification in
                    HStack(spacing: 12) {
                        Image(systemName: notification.icon)
                            .foregroundStyle(notification.tint)
                            .frame(width: 26)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(notification.title)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(3)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(notification.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(nil)
                                .fixedSize(horizontal: false, vertical: true)
                                .multilineTextAlignment(.leading)
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                        if notification.action == .remove {
                            Button(role: .destructive) {
                                onRemove(notification)
                            } label: {
                                Label("Remove", systemImage: "trash")
                            }
                        } else {
                            Button {
                                onDismiss(notification)
                            } label: {
                                Label("Dismiss", systemImage: "checkmark")
                            }
                            .tint(accentColor)
                        }
                    }
                }
            }
        }
        .navigationTitle("Notifications")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !notifications.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Clear All") {
                        onClearAll()
                    }
                    .foregroundStyle(.red)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done") { dismiss() }
                    .foregroundStyle(accentColor)
            }
        }
    }
}

private struct NotificationBellButton: View {
    let count: Int
    let tint: Color

    private var badgeText: String {
        count > 99 ? "99+" : "\(count)"
    }

    var body: some View {
        ZStack {
            Image(systemName: "bell.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 40, alignment: .center)
        }
        .frame(width: 54, height: 48, alignment: .center)
        .overlay(alignment: .topTrailing) {
            if count > 0 {
                Text(badgeText)
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .padding(.horizontal, badgeText.count >= 3 ? 7 : 6)
                    .padding(.vertical, 3)
                    .frame(minWidth: badgeText.count >= 3 ? 30 : 22)
                    .background(Color.red, in: Capsule())
                    .overlay(
                        Capsule()
                            .stroke(Color(.systemBackground), lineWidth: 1.25)
                    )
                    .padding(.trailing, 2)
                    .padding(.top, 1)
                    .accessibilityLabel("\(count) unread notifications")
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
    }
}
