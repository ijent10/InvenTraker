import SwiftUI

struct TodayView: View {
    @EnvironmentObject private var session: AppSession
    let openIssue: (WorkShortcut) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
            if let today = session.workspace?.today {
                if today.issues.isEmpty {
                    ContentUnavailableView("Nothing needs attention", systemImage: "checkmark.circle.fill", description: Text("Current inventory, expiry, and order signals are clear."))
                } else {
                    Text("Routine work is grouped together. Timed deadlines stay separate.")
                        .font(.subheadline).foregroundStyle(session.theme.mutedColor)
                    ForEach(TodayPresentation.groups(today.issues)) { group in
                        TodayIssueCard(group: group, open: open)
                    }
                }
            } else {
                ContentUnavailableView("Today is unavailable", systemImage: "clock.badge.questionmark", description: Text("Pull to refresh after the server is updated."))
            }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .tourTarget(.today)
        }
        .background(session.theme.backgroundColor)
        .navigationTitle("Today")
        .refreshable { await session.loadWorkspace(storeId: session.selectedStoreId, quiet: true) }
    }

    private func open(_ issue: MobileTodayIssue) {
        switch issue.action.kind {
        case "orders": openIssue(.orders)
        case "spot_check": openIssue(.spotCheck)
        case "waste": openIssue(.waste)
        case "restock": openIssue(.restock)
        case "receiving": openIssue(.receiving)
        default: openIssue(.inventory)
        }
    }
}

private struct TodayIssueCard: View {
    @EnvironmentObject private var session: AppSession
    let group: TodayIssueGroup
    let open: (MobileTodayIssue) -> Void
    @State private var expanded = false
    private var first: MobileTodayIssue { group.issues[0] }
    private var critical: Bool { group.issues.contains { $0.severity == "critical" } }
    private var tint: Color { critical ? AppTheme.danger : session.theme.accentColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: group.timed ? "clock.badge.exclamationmark" : group.icon)
                    .font(.title3.weight(.semibold)).foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 5) {
                    Text(group.title).font(.headline).foregroundStyle(session.theme.textColor)
                    if group.timed, let deadline = first.deadline, let date = workspaceDate(deadline) {
                        Text("Due \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(tint)
                    } else {
                        Text("\(group.issues.count) \(group.issues.count == 1 ? "item" : "items") need attention")
                            .font(.subheadline).foregroundStyle(session.theme.mutedColor)
                    }
                }
                Spacer(minLength: 0)
            }
            if group.issues.count == 1 {
                Text(first.detail).font(.subheadline).foregroundStyle(session.theme.mutedColor)
            } else {
                DisclosureGroup(isExpanded: $expanded) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(group.issues) { issue in
                            Button { open(issue) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(issue.title).font(.subheadline.weight(.semibold)).foregroundStyle(session.theme.textColor)
                                    Text(issue.detail).font(.caption).foregroundStyle(session.theme.mutedColor)
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.top, 10)
                } label: {
                    Text(expanded ? "Hide items" : "See all \(group.issues.count) items").font(.subheadline.weight(.medium))
                }
            }
            Button { open(first) } label: {
                HStack {
                    Text(group.issues.count == 1 ? first.suggestedAction : actionTitle).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.right")
                }
                .font(.subheadline.weight(.semibold)).foregroundStyle(session.theme.accentColor)
                .frame(minHeight: 44)
            }.buttonStyle(.plain)
        }
        .padding(16)
        .appSurface()
        .accessibilityElement(children: .contain)
    }

    private var actionTitle: String {
        switch group.actionKind {
        case "spot_check": "Start spot checks"
        case "orders": "Review orders"
        case "waste": "Review expiry and discards"
        default: "Open inventory"
        }
    }
}
