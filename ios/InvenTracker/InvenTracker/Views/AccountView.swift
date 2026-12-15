import SwiftUI

struct AccountView: View {
    var customizeHome: () -> Void = {}
    var showTour: () -> Void = {}
    var guideStep: GuideStep? = nil
    @EnvironmentObject private var session: AppSession
    @Environment(\.openURL) private var openURL
    @State private var unconfirmedChanges = 0
    @State private var confirmReviewedChanges = false

    var body: some View {
        ScrollViewReader { scroll in
        List {
            if let member = session.workspace?.session.member {
                Section {
                    HStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.fill").font(.system(size: 46)).foregroundStyle(session.theme.accentColor)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(member.name).font(.headline)
                            Text(member.jobTitle).font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 6)
                }
                Section("Employee") {
                    LabeledContent("Employee ID", value: member.employeeId)
                    LabeledContent("Department", value: member.department)
                    LabeledContent("Location", value: member.location)
                    LabeledContent("Email", value: member.email)
                }
            }
            Section("System") {
                Label("Connected to InvenTracker", systemImage: "checkmark.icloud.fill")
                    .foregroundStyle(session.theme.secondaryColor)
            }
            Section {
                if session.canViewInventory {
                    Label(session.canUpdateInventory ? "Inventory counts and stock updates" : "Inventory viewing", systemImage: "shippingbox.fill")
                }
                if session.canViewOrders {
                    Label(session.canSubmitOrders ? "Order viewing and submission" : "Order viewing", systemImage: "cart.fill")
                }
                if session.canViewHealthChecks {
                    Label("Health check viewing", systemImage: "checklist")
                }
                if !session.canViewInventory && !session.canViewOrders && !session.canViewHealthChecks {
                    Text("No operational modules are enabled for this account.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Mobile access")
            } footer: {
                Text("Access is controlled in the web portal. Pull to refresh or reopen the app after a permission change.")
            }
            if unconfirmedChanges > 0 {
                Section("Unconfirmed changes") {
                    Text("A previous version could not confirm \(unconfirmedChanges) changes. Check activity history to see which changes were saved before trying them again.")
                    Button("Open activity history") { openURL(AppConfig.baseURL.appendingPathComponent("history")) }
                    Button("I’ve checked these changes") { confirmReviewedChanges = true }
                }
            }
            Section("App") {
                Button(action: showTour) { Label("Take a quick tour", systemImage: "sparkles") }
                if AppConfig.workspaceLayoutV2Enabled {
                    Button(action: customizeHome) { Label("Customize your home screen", systemImage: "square.grid.2x2") }
                        .id(GuideTarget.accountCustomize)
                        .tourTarget(.accountCustomize)
                }
                if session.hasWorkAccess {
                    NavigationLink { WorkTabSettingsView() } label: {
                        HStack(spacing: 12) {
                            Image(systemName: session.workShortcut.icon)
                                .foregroundStyle(session.theme.accentColor)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Shortcut button")
                                Text("Currently opens \(session.workShortcut.title)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                NavigationLink { AppearanceSettingsView() } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "paintpalette.fill")
                            .foregroundStyle(session.theme.secondaryColor)
                            .frame(width: 24)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Appearance")
                            Text(session.theme.name ?? "Personal theme")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Section { Button("Sign out", role: .destructive) { Task { await session.signOut() } } }
        }
        .navigationTitle("Account")
        .scrollContentBackground(.hidden)
        .background(session.theme.backgroundColor)
        .task(id: guideStep) {
            if guideStep == .customizeEntry {
                await Task.yield()
                scroll.scrollTo(GuideTarget.accountCustomize, anchor: .center)
            }
        }
        .task(id: session.workspace?.session.uid) { unconfirmedChanges = await session.api.legacyUnconfirmedOperationCount() }
        .confirmationDialog("Have you checked which changes were saved?", isPresented: $confirmReviewedChanges, titleVisibility: .visible) {
            Button("Clear reviewed notices") {
                Task {
                    await session.api.clearReviewedLegacyOperations()
                    unconfirmedChanges = await session.api.legacyUnconfirmedOperationCount()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This only clears the notices on this iPhone. It does not undo any saved stock changes. Only repeat a change if activity history confirms it was not saved.")
        }
        }
    }
}

struct AppearanceSettingsView: View {
    @EnvironmentObject private var session: AppSession
    @AppStorage(MobileAppearance.defaultsKey) private var appearance = MobileAppearance.system.rawValue

    var body: some View {
        List {
            Section("Appearance") {
                Picker("Color mode", selection: $appearance) {
                    ForEach(MobileAppearance.allCases, id: \.rawValue) { mode in Text(mode.rawValue).tag(mode.rawValue) }
                }
                .pickerStyle(.segmented)
                Text("Every theme adapts to this setting. System follows your iPhone’s appearance.")
                    .font(.caption).foregroundStyle(session.theme.mutedColor)
            }
            Section {
                ForEach(Array(session.availableThemes.enumerated()), id: \.offset) { _, theme in
                    Button {
                        Task { await session.updateTheme(theme) }
                    } label: {
                        ThemeChoiceRow(theme: theme, selected: theme.paletteIdentity == session.theme.paletteIdentity)
                    }
                    .buttonStyle(.plain)
                    .disabled(session.isWorking)
                }
            } header: {
                Text("Themes")
            } footer: {
                Text("Your saved themes stay in sync with the website and other signed-in devices.")
            }
            Section {
                NavigationLink {
                    CreateThemeView()
                } label: {
                    Label("Create new theme", systemImage: "plus.circle.fill")
                        .foregroundStyle(session.theme.accentColor)
                }
            }
        }
        .navigationTitle("Themes")
        .scrollContentBackground(.hidden)
        .background(session.theme.backgroundColor)
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ThemeChoiceRow: View {
    @EnvironmentObject private var session: AppSession
    let theme: MobileTheme
    let selected: Bool

    var body: some View {
        HStack(spacing: 13) {
            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.accentColor)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.secondaryColor)
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(theme.panelColor)
            }
            .frame(width: 54, height: 42)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(theme.controlBorderColor, lineWidth: 1)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(theme.name ?? "Personal theme")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(session.theme.textColor)
            }
            Spacer(minLength: 8)
            if selected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.title3)
                    .foregroundStyle(session.theme.accentColor)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct CreateThemeView: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var accent = Color(hex: "#2563eb")
    @State private var secondary = Color(hex: "#14b8a6")
    @State private var background = Color(hex: "#eff6ff")

    private var draft: MobileTheme {
        MobileTheme.newTheme(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            accent: accent.hexString,
            secondary: secondary.hexString,
            background: background.hexString
        )
    }

    var body: some View {
        Form {
            Section("New theme") {
                TextField("Theme name", text: $name)
                    .textInputAutocapitalization(.words)
                ColorPicker("Primary color", selection: $accent, supportsOpacity: false)
                ColorPicker("Secondary color", selection: $secondary, supportsOpacity: false)
                ColorPicker("Background color", selection: $background, supportsOpacity: false)
            }

            Section("Preview") {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(draft.backgroundColor)
                        .frame(height: 62)
                        .overlay(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(draft.accentColor)
                                .frame(width: 96, height: 36)
                                .padding(.leading, 12)
                        }
                    Circle()
                        .fill(draft.secondaryColor)
                        .frame(width: 38, height: 38)
                }
            }

            Section {
                Button("Create theme") {
                    Task {
                        if await session.createTheme(draft) {
                            dismiss()
                        }
                    }
                }
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session.isWorking)
            } footer: {
                Text("Your colors become a matching palette for both light and dark appearances, then sync to your account.")
            }
        }
        .navigationTitle("Create theme")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct NotificationsView: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                let notifications = session.workspace?.notifications ?? []
                if notifications.isEmpty {
                    ContentUnavailableView("Nothing to show", systemImage: "bell.slash")
                } else {
                    ScrollView {
                    LazyVStack(spacing: 12) {
                    ForEach(notifications) { notification in
                        Button { Task { await session.readNotifications([notification.id]) } } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(notification.title).font(.body.weight(.semibold)).foregroundStyle(session.theme.textColor)
                                if !notification.read { Circle().fill(session.theme.accentColor).frame(width: 7, height: 7) }
                            }
                            Text(notification.detail).font(.subheadline).foregroundStyle(session.theme.mutedColor)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .appSurface()
                        }
                        .buttonStyle(.plain)
                    }
                    }.padding(16)
                    }
                }
            }
            .navigationTitle("Notifications")
            .background(session.theme.backgroundColor)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
