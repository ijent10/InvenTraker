import SwiftUI

// The tour navigates the real workspace. It never writes inventory or layout changes.
enum GuideTarget: Hashable {
    case home, accountCustomize, widgetEditor, today, inventoryList, inventoryAdd
    case itemStock, itemDetails, shortcutBar, allToolsButton, allToolsList, shortcutOptions
}

enum GuideStep: String, CaseIterable {
    case home, customizeEntry, widgets, today, inventory, itemStock, itemDetails, addInventory
    case shortcut, toolsEntry, tools, shortcutSettings

    var target: GuideTarget {
        switch self {
        case .home: .home
        case .customizeEntry: .accountCustomize
        case .widgets: .widgetEditor
        case .today: .today
        case .inventory: .inventoryList
        case .addInventory: .inventoryAdd
        case .itemStock: .itemStock
        case .itemDetails: .itemDetails
        case .shortcut: .shortcutBar
        case .toolsEntry: .allToolsButton
        case .tools: .allToolsList
        case .shortcutSettings: .shortcutOptions
        }
    }

    var title: String {
        switch self {
        case .home: "Start with Home"
        case .customizeEntry: "Make Home yours"
        case .widgets: "Your widgets, your way"
        case .today: "Your work for today"
        case .inventory: "Meet your inventory"
        case .addInventory: "Add something new"
        case .itemStock: "Read an item’s stock"
        case .itemDetails: "Get to know the item"
        case .shortcut: "Your one-tap action"
        case .toolsEntry: "There’s more behind this button"
        case .tools: "All your tools live here"
        case .shortcutSettings: "Choose your favorite action"
        }
    }

    @MainActor func instructions(_ session: AppSession) -> String {
        switch self {
        case .home:
            "Home is your store’s dashboard. Your widgets keep the information you use most together. Next, we’ll show where to customize them."
        case .customizeEntry:
            "We’ve opened Account. Customize your home screen opens the widget editor. Let’s take a look."
        case .widgets:
            "You’re looking at your actual Home editor. Add Widget opens the choices. Move a widget using its handle, resize it from its lower corner, then tap Done to save."
        case .today:
            "Today brings together work that needs attention. Routine items share a card; order cutoffs keep their own deadline. Open a card to see its items or start the task."
        case .inventory:
            session.inventory.isEmpty ? "This is your store’s Inventory. Once you add an item, tap it to see its stock and product details." : "These are your store’s actual items. Search by name or SKU, scan a barcode, or tap an item. Next, we’ll open one and look at its stock and details."
        case .addInventory:
            "Back in Inventory, this plus button opens Add item. It takes you to the stock-item form in the web portal. After saving, return here and pull down to refresh."
        case .itemStock:
            "This item’s stock is split between the sales floor and backstock. Par is the target; Reorder at is the stock level that needs attention."
        case .itemDetails:
            "The item also keeps its SKU, department, location, vendor and expiration settings. Photos, batches and nutrition appear here when they’re available."
        case .shortcut:
            "Your customizable bottom-bar button currently opens \(session.workShortcut.title). It keeps your favorite task one tap away."
        case .toolsEntry:
            "The four-square All work button opens the full tool list from \(session.workShortcut.title). You can also use Tools at the top left of Home."
        case .tools:
            "This is the actual Work Tools list. Your assigned permissions determine which tools you can open. Your shortcut is just one of these tools."
        case .shortcutSettings:
            "Account → Shortcut button is where you change that bottom-bar action. Choose an available tool here whenever your workflow changes."
        }
    }
}

// Geometry changes update only the overlay, never the workspace or every tab.
@MainActor
final class GuideGeometry: ObservableObject {
    struct Frame { let owner: UUID; let rect: CGRect }
    @Published private(set) var frames: [GuideTarget: Frame] = [:]
    func record(_ target: GuideTarget, owner: UUID, rect: CGRect) {
        guard rect.width > 1, rect.height > 1, !rect.isInfinite, !rect.isNull else { return }
        let aligned = rect.integral
        guard frames[target]?.owner != owner || frames[target]?.rect != aligned else { return }
        frames[target] = Frame(owner: owner, rect: aligned)
    }
    func remove(_ target: GuideTarget, owner: UUID) {
        if frames[target]?.owner == owner { frames.removeValue(forKey: target) }
    }
}

@MainActor
final class GuidedTourController: ObservableObject {
    @Published var step: GuideStep?
    let geometry = GuideGeometry()
}

private struct GuidedTourKey: EnvironmentKey {
    static let defaultValue: GuidedTourController? = nil
}
extension EnvironmentValues {
    var guidedTour: GuidedTourController? {
        get { self[GuidedTourKey.self] }
        set { self[GuidedTourKey.self] = newValue }
    }
}

private struct TourFrameReporter: View {
    @ObservedObject var guide: GuidedTourController
    let target: GuideTarget
    @State private var owner = UUID()
    var body: some View {
        if guide.step?.target == target {
        Color.clear
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global).integral } action: { rect in
                guide.geometry.record(target, owner: owner, rect: rect)
            }
            .onDisappear { guide.geometry.remove(target, owner: owner) }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        }
    }
}
private struct TourTargetModifier: ViewModifier {
    @Environment(\.guidedTour) private var guide
    let target: GuideTarget
    var explicitGuide: GuidedTourController? = nil
    func body(content: Content) -> some View {
        content.background { if let guide = explicitGuide ?? guide { TourFrameReporter(guide: guide, target: target) } }
    }
}
extension View {
    func tourTarget(_ target: GuideTarget, guide: GuidedTourController? = nil) -> some View { modifier(TourTargetModifier(target: target, explicitGuide: guide)) }
}

struct GuidedTourOverlay: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var guide: GuidedTourController
    @ObservedObject var geometryStore: GuideGeometry
    let steps: [GuideStep]
    let next: () -> Void
    let back: () -> Void
    let finish: () -> Void
    @AccessibilityFocusState private var headingFocused: Bool

    init(guide: GuidedTourController, steps: [GuideStep], next: @escaping () -> Void, back: @escaping () -> Void, finish: @escaping () -> Void) {
        self.guide = guide; self.geometryStore = guide.geometry
        self.steps = steps; self.next = next; self.back = back; self.finish = finish
    }

    var body: some View {
        if let step = guide.step {
            GeometryReader { geometry in
                let rect = spotlight(step, geometry: geometry)
                let position = steps.firstIndex(of: step) ?? 0
                ZStack {
                    Path { path in
                        path.addRect(CGRect(origin: .zero, size: geometry.size).insetBy(dx: -100, dy: -100))
                        if let rect { path.addRoundedRect(in: rect, cornerSize: CGSize(width: 16, height: 16)) }
                    }
                    .fill(.black.opacity(0.58), style: FillStyle(eoFill: true))
                    .ignoresSafeArea()
                    if let rect {
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(session.theme.accentColor, lineWidth: 3)
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)
                            .accessibilityHidden(true)
                    }
                    VStack {
                        if rect == nil || (rect?.midY ?? 0) < geometry.size.height * 0.52 { Spacer(minLength: 0) }
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Label("Quick tour · \(position + 1) of \(steps.count)", systemImage: "sparkles")
                                    .font(.caption.weight(.semibold)).foregroundStyle(session.theme.mutedColor)
                                Spacer()
                                Button("Skip", action: finish).frame(minWidth: 44, minHeight: 44).accessibilityIdentifier("tour-skip")
                            }
                            Text(step.title).font(.title2.bold()).accessibilityAddTraits(.isHeader).accessibilityFocused($headingFocused)
                            ScrollView {
                                Text(step.instructions(session)).font(.body).fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 132)
                            HStack(spacing: 12) {
                                if position > 0 { Button("Back", action: back).frame(minWidth: 52, minHeight: 44).accessibilityIdentifier("tour-back") }
                                Button(action: next) {
                                    Label(position == steps.count - 1 ? "Let’s go" : "Next", systemImage: position == steps.count - 1 ? "checkmark" : "arrow.right")
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .buttonStyle(.borderedProminent)
                                .foregroundStyle(session.theme.buttonTextColor)
                                .accessibilityIdentifier("tour-next")
                            }
                        }
                        .padding(18)
                        .foregroundStyle(session.theme.textColor)
                        .background(session.theme.panelStrongColor, in: RoundedRectangle(cornerRadius: 22))
                        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(session.theme.controlBorderColor) }
                        .shadow(color: .black.opacity(0.22), radius: 24, y: 8)
                        .frame(maxWidth: 500)
                        if (rect?.midY ?? 0) >= geometry.size.height * 0.52 { Spacer(minLength: 0) }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .animation(reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled ? nil : .easeInOut(duration: 0.2), value: step)
                .onChange(of: step) { _, _ in headingFocused = true }
            }
            .accessibilityIdentifier("guided-tour")
        }
    }

    private func spotlight(_ step: GuideStep, geometry: GeometryProxy) -> CGRect? {
        let bounds = CGRect(origin: .zero, size: geometry.size)
        if step.target == .shortcutBar {
            return CGRect(x: 10, y: max(0, geometry.size.height - 78), width: geometry.size.width - 20, height: 72)
        }
        let origin = geometry.frame(in: .global).origin
        if let frame = geometryStore.frames[step.target]?.rect {
            let local = frame.offsetBy(dx: -origin.x, dy: -origin.y).insetBy(dx: -5, dy: -5)
            let clipped = local.intersection(bounds.insetBy(dx: 6, dy: 6))
            if !clipped.isNull, clipped.width > 5, clipped.height > 5 { return clipped }
        }
        if step.target == .allToolsButton { return CGRect(x: 12, y: 3, width: 52, height: 46) }
        return nil
    }
}
