import SwiftUI
import SwiftData

/// Restock flow:
/// 1) Count what is currently on the sales floor (front stock)
/// 2) Calculate how much to pull from back stock up to the floor max
/// 3) Apply the transfer and update inventory batches
struct RestockView: View {
    @Environment(\.modelContext) private var modelContext
    @EnvironmentObject private var session: AccountSessionStore
    @Query(filter: #Predicate<InventoryItem> { !$0.isArchived }) private var items: [InventoryItem]
    @StateObject private var settings = AppSettings.shared
    @StateObject private var scannerService = BarcodeScannerService()

    @State private var showingScanner = false
    @State private var showingManualEntry = false
    @State private var activeDraftItem: RestockDraftItem?
    @State private var drafts: [RestockDraftItem] = []
    @State private var statusMessage = ""
    @State private var showingStatus = false
    @State private var errorMessage = ""
    @State private var showingError = false
    @State private var isApplying = false

    private var canRestock: Bool {
        session.canPerform(.spotCheck)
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

    private var itemsByID: [UUID: InventoryItem] {
        Dictionary(uniqueKeysWithValues: scopedItems.map { ($0.id, $0) })
    }

    private var restockableItems: [InventoryItem] {
        scopedItems.filter(\.shouldAppearInRestockSuggestions)
    }

    var body: some View {
        VStack(spacing: 16) {
            header
            actionButtons
            planList
            applyButton
        }
        .padding(.horizontal)
        .padding(.bottom, 24)
        .navigationTitle("Restock")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showingScanner) {
            BarcodeScannerSheet(scannerService: scannerService) { scannedCode in
                handleScannedCode(scannedCode)
            }
        }
        .sheet(isPresented: $showingManualEntry) {
            RestockManualItemSelector(items: restockableItems) { selected in
                openDraftEditor(for: selected)
            }
        }
        .sheet(item: $activeDraftItem) { draft in
            if let item = itemsByID[draft.itemID] {
                RestockCountSheet(
                    item: item,
                    existingDraft: draft
                ) { saved in
                    upsertDraft(saved)
                }
            }
        }
        .alert("Restock Complete", isPresented: $showingStatus) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(statusMessage)
        }
        .alert("Could not restock", isPresented: $showingError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage)
        }
    }

    private var header: some View {
        VStack(spacing: 10) {
            Image(systemName: "arrow.up.circle.fill")
                .font(.system(size: 72))
                .foregroundStyle(settings.accentColor.gradient)
            Text("Sales Floor Restock")
                .font(.title2.weight(.bold))
            Text("Scan floor counts, then we calculate what to pull from back stock.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            ContextTipCard(context: .inventory, accentColor: settings.accentColor)
        }
        .padding(.top, 8)
    }

    private var actionButtons: some View {
        VStack(spacing: 10) {
            Button {
                showingScanner = true
            } label: {
                Label("Scan Item", systemImage: "barcode.viewfinder")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(settings.accentColor)
            .disabled(!canRestock)

            Button {
                showingManualEntry = true
            } label: {
                Label("Manual Item", systemImage: "hand.tap")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.bordered)
            .disabled(!canRestock || restockableItems.isEmpty)
        }
    }

    private var planList: some View {
        Group {
            if drafts.isEmpty {
                VStack(spacing: 8) {
                    Text("No restock items yet.")
                        .font(.subheadline.weight(.semibold))
                    Text("Scan or manually choose an item to add it to this restock run.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(18)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(drafts) { draft in
                            restockRow(for: draft)
                        }
                    }
                }
                .frame(maxHeight: 320)
            }
        }
    }

    private func restockRow(for draft: RestockDraftItem) -> some View {
        let recommendation = recommendation(for: draft)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(draft.itemName)
                    .font(.headline)
                Spacer()
                Button("Edit") {
                    activeDraftItem = draft
                }
                .buttonStyle(.bordered)
                Button(role: .destructive) {
                    drafts.removeAll { $0.itemID == draft.itemID }
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.plain)
            }

            Text("Floor counted: \(draft.countedFront.formattedQuantity())")
                .font(.subheadline)
            Text("Floor max: \(draft.targetFront.formattedQuantity())")
                .font(.subheadline)
            Text("Pull from back: \(recommendation.pullFromBack.formattedQuantity())")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(settings.accentColor)
            Text("Result: Front \(recommendation.resultingFront.formattedQuantity()) • Back \(recommendation.resultingBack.formattedQuantity())")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var applyButton: some View {
        Button {
            applyRestockPlan()
        } label: {
            Text(isApplying ? "Applying..." : "Done Restocking")
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
        }
        .buttonStyle(.borderedProminent)
        .tint(.green)
        .disabled(!canRestock || drafts.isEmpty || isApplying)
    }

    private func handleScannedCode(_ rawCode: String) {
        let normalized = normalizeScanCode(rawCode)
        guard !normalized.isEmpty else { return }
        guard let matched = findItem(for: normalized) else {
            errorMessage = "Scanned barcode is not in this store inventory yet."
            showingError = true
            return
        }
        openDraftEditor(for: matched)
    }

    private func normalizeScanCode(_ raw: String) -> String {
        raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
    }

    private func findItem(for scannedCode: String) -> InventoryItem? {
        if let upcMatch = scopedItems.first(where: { normalizeScanCode($0.upc ?? "").caseInsensitiveCompare(scannedCode) == .orderedSame }) {
            return upcMatch
        }
        return scopedItems.first { item in
            item.batches.contains {
                normalizeScanCode($0.packageBarcode ?? "").caseInsensitiveCompare(scannedCode) == .orderedSame
            }
        }
    }

    private func openDraftEditor(for item: InventoryItem) {
        if let existing = drafts.first(where: { $0.itemID == item.id }) {
            activeDraftItem = existing
            return
        }

        guard item.shouldAppearInRestockSuggestions else {
            errorMessage = "No back stock is available for \(item.name)."
            showingError = true
            return
        }

        let suggestedMax = max(item.frontStockQuantity, item.effectiveRestockMaxQuantity)
        activeDraftItem = RestockDraftItem(
            itemID: item.id,
            itemName: item.name,
            countedFront: item.frontStockQuantity,
            targetFront: suggestedMax,
            frontExpirationDate: item.batches
                .filter { $0.stockArea == .frontOfHouse }
                .map(\.expirationDate)
                .min()
        )
    }

    private func upsertDraft(_ draft: RestockDraftItem) {
        guard recommendation(for: draft).pullFromBack > 0 else {
            drafts.removeAll { $0.itemID == draft.itemID }
            statusMessage = "\(draft.itemName) does not need a back-stock pull."
            showingStatus = true
            return
        }

        if let index = drafts.firstIndex(where: { $0.itemID == draft.itemID }) {
            drafts[index] = draft
        } else {
            drafts.append(draft)
        }
        drafts.sort { $0.itemName.localizedCaseInsensitiveCompare($1.itemName) == .orderedAscending }
    }

    private func recommendation(for draft: RestockDraftItem) -> RestockRecommendation {
        guard let item = itemsByID[draft.itemID] else {
            return RestockRecommendation(pullFromBack: 0, resultingFront: draft.countedFront, resultingBack: 0)
        }
        let countedFront = max(0, draft.countedFront)
        let targetFront = max(countedFront, draft.targetFront)
        let needed = max(0, targetFront - countedFront)
        let availableBack = max(0, item.backStockQuantity)
        let pull = min(needed, availableBack)
        return RestockRecommendation(
            pullFromBack: pull,
            resultingFront: countedFront + pull,
            resultingBack: max(0, availableBack - pull)
        )
    }

    private func applyRestockPlan() {
        guard !isApplying else { return }
        guard !drafts.isEmpty else { return }
        guard canRestock else { return }
        isApplying = true

        var appliedCount = 0
        var pullTotal = 0.0
        var actionJobs: [(payload: ActionPayload, refs: AuditObjectRefs, baseRevision: Int)] = []

        for draft in drafts {
            guard let item = itemsByID[draft.itemID] else { continue }
            guard recommendation(for: draft).pullFromBack > 0 else { continue }
            let previousTotal = item.totalQuantity
            let result = applyDraft(draft, to: item)
            pullTotal += result.pulledFromBack
            appliedCount += 1

            modelContext.insert(
                SpotCheckInsightAction(
                    organizationId: item.organizationId,
                    storeId: item.storeId,
                    itemIDSnapshot: item.id,
                    itemNameSnapshot: item.name,
                    itemPriceSnapshot: item.price,
                    previousQuantity: previousTotal,
                    countedQuantity: item.totalQuantity
                )
            )

            if let organizationId = session.activeOrganizationId {
                let payload = ActionPayload.spotCheckSetCount(
                    SpotCheckSetCountPayload(
                        itemId: item.id.uuidString,
                        newTotal: item.totalQuantity,
                        batchCount: item.batches.count
                    )
                )
                let refs = AuditObjectRefs(
                    organizationId: organizationId,
                    storeId: item.storeId,
                    itemId: item.id.uuidString,
                    orderId: nil,
                    batchIds: item.batches.map { $0.id.uuidString }
                )
                actionJobs.append((payload: payload, refs: refs, baseRevision: max(item.revision - 1, 0)))
            }
        }

        do {
            try modelContext.save()
            drafts.removeAll()
            statusMessage = appliedCount > 0
                ? "Updated \(appliedCount) item(s). Pulled \(pullTotal.formattedQuantity()) units from back stock."
                : "No items needed a back-stock pull."
            showingStatus = true
        } catch {
            errorMessage = "Changes could not be saved."
            showingError = true
        }

        for job in actionJobs {
            Task {
                await ActionSyncService.shared.logAndApply(
                    action: job.payload,
                    refs: job.refs,
                    baseRevision: job.baseRevision,
                    session: session,
                    modelContext: modelContext
                )
            }
        }

        isApplying = false
    }

    private func applyDraft(_ draft: RestockDraftItem, to item: InventoryItem) -> RestockApplyResult {
        let countedFront = max(0, draft.countedFront)
        let plan = recommendation(for: draft)
        var remainingPull = plan.pullFromBack
        let pullTarget = plan.pullFromBack
        let fallbackExpiration = defaultExpirationDate(for: item)

        item.batches.removeAll { $0.stockArea == .frontOfHouse }

        if countedFront > 0 {
            let frontBatch = Batch(
                quantity: countedFront,
                expirationDate: item.hasExpiration ? (draft.frontExpirationDate ?? fallbackExpiration) : .distantFuture,
                stockArea: .frontOfHouse,
                organizationId: item.organizationId,
                storeId: item.storeId
            )
            frontBatch.item = item
            item.batches.append(frontBatch)
        }

        let backBatches = item.batches
            .filter { $0.stockArea == .backOfHouse }
            .sorted { $0.expirationDate < $1.expirationDate }

        for batch in backBatches where remainingPull > 0 {
            let moved = min(remainingPull, max(0, batch.quantity))
            guard moved > 0 else { continue }
            batch.quantity = max(0, batch.quantity - moved)
            remainingPull -= moved

            let frontBatch = Batch(
                quantity: moved,
                expirationDate: item.hasExpiration ? batch.expirationDate : .distantFuture,
                receivedDate: batch.receivedDate,
                packageBarcode: batch.packageBarcode,
                packageWeight: batch.packageWeight,
                packagePrice: batch.packagePrice,
                reworkCount: batch.reworkCount,
                stockArea: .frontOfHouse,
                organizationId: item.organizationId,
                storeId: item.storeId
            )
            frontBatch.item = item
            item.batches.append(frontBatch)
        }

        item.batches.removeAll { $0.quantity <= 0 }
        item.lastModified = Date()
        item.revision += 1
        item.updatedByUid = session.firebaseUser?.id
        return RestockApplyResult(pulledFromBack: max(0, pullTarget - remainingPull))
    }

    private func defaultExpirationDate(for item: InventoryItem) -> Date {
        guard item.hasExpiration else { return .distantFuture }
        let days = max(1, item.effectiveDefaultExpiration)
        return Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
    }
}

private struct RestockDraftItem: Identifiable {
    let itemID: UUID
    var itemName: String
    var countedFront: Double
    var targetFront: Double
    var frontExpirationDate: Date?

    var id: UUID { itemID }
}

private struct RestockRecommendation {
    let pullFromBack: Double
    let resultingFront: Double
    let resultingBack: Double
}

private struct RestockApplyResult {
    let pulledFromBack: Double
}

private struct RestockManualItemSelector: View {
    @Environment(\.dismiss) private var dismiss
    let items: [InventoryItem]
    let onSelect: (InventoryItem) -> Void
    @State private var searchText = ""

    private var filteredItems: [InventoryItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !query.isEmpty else {
            return items.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        }
        return items
            .filter {
                $0.name.lowercased().contains(query) ||
                ($0.upc ?? "").lowercased().contains(query) ||
                $0.tags.contains(where: { $0.lowercased().contains(query) })
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        NavigationStack {
            List(filteredItems) { item in
                Button {
                    onSelect(item)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name)
                            .font(.headline)
                        Text("Back: \(item.backStockQuantity.formattedQuantity()) • Front: \(item.frontStockQuantity.formattedQuantity())")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .buttonStyle(.plain)
            }
            .searchable(text: $searchText, prompt: "Find item by name, tag, or UPC")
            .navigationTitle("Choose Item")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

private struct RestockCountSheet: View {
    @Environment(\.dismiss) private var dismiss
    let item: InventoryItem
    let existingDraft: RestockDraftItem
    let onSave: (RestockDraftItem) -> Void

    @State private var countedFrontText = ""
    @State private var targetFrontText = ""
    @State private var frontExpirationDate = Date()
    @StateObject private var settings = AppSettings.shared

    private var parsedCountedFront: Double {
        max(0, Double(countedFrontText) ?? 0)
    }

    private var parsedTargetFront: Double {
        max(parsedCountedFront, Double(targetFrontText) ?? parsedCountedFront)
    }

    private var recommendedPull: Double {
        min(max(0, parsedTargetFront - parsedCountedFront), max(0, item.backStockQuantity))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Current Stock") {
                    Text("Back: \(settings.formattedQuantityForDisplay(item.backStockQuantity, item: item))")
                    Text("Front: \(settings.formattedQuantityForDisplay(item.frontStockQuantity, item: item))")
                }

                Section("Counted on Sales Floor") {
                    TextField("Counted front stock", text: $countedFrontText)
                        .keyboardType(.decimalPad)
                    TextField("Floor max", text: $targetFrontText)
                        .keyboardType(.decimalPad)

                    if item.hasExpiration {
                        DatePicker("Front expiration", selection: $frontExpirationDate, displayedComponents: .date)
                    }
                }

                Section("Recommendation") {
                    Text("Pull from back: \(settings.formattedQuantityForDisplay(recommendedPull, item: item))")
                    Text("Resulting front: \(settings.formattedQuantityForDisplay(parsedCountedFront + recommendedPull, item: item))")
                }
            }
            .navigationTitle(item.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        onSave(
                            RestockDraftItem(
                                itemID: item.id,
                                itemName: item.name,
                                countedFront: parsedCountedFront,
                                targetFront: parsedTargetFront,
                                frontExpirationDate: item.hasExpiration ? frontExpirationDate : nil
                            )
                        )
                        dismiss()
                    }
                    .disabled(recommendedPull <= 0)
                }
            }
            .onAppear {
                countedFrontText = existingDraft.countedFront.formattedQuantity()
                targetFrontText = max(existingDraft.targetFront, existingDraft.countedFront).formattedQuantity()
                frontExpirationDate = existingDraft.frontExpirationDate ?? defaultExpirationDate()
            }
        }
    }

    private func defaultExpirationDate() -> Date {
        let days = max(1, item.effectiveDefaultExpiration)
        return Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
    }
}
