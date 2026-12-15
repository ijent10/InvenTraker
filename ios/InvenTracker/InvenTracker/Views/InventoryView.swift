import ImageIO
import SwiftUI

struct InventoryView: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.guidedTour) private var guide
    @Environment(\.openURL) private var openURL
    @State private var search = ""
    @State private var scanEntry = false
    @State private var showAddItem = false

    private var filtered: [InventoryItem] {
        guard !search.isEmpty else { return session.sortedInventory }
        let query = search.lowercased()
        return session.sortedInventory.filter {
            [$0.name, $0.sku, $0.department, $0.category, $0.location].contains { $0.lowercased().contains(query) }
        }
    }

    var body: some View {
        let visibleItems = filtered
        Group {
            if visibleItems.isEmpty {
                ContentUnavailableView("No inventory found", systemImage: "shippingbox", description: Text(search.isEmpty ? "This store has no inventory records yet." : "Try a different name or SKU."))
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(visibleItems) { item in
                            NavigationLink {
                                InventoryDetailView(item: item)
                            } label: {
                                InventoryRow(item: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                }
                .background(Color(uiColor: .systemGroupedBackground))
            }
        }
        .tourTarget(.inventoryList)
        .navigationTitle("Inventory")
        .searchable(text: $search, prompt: "Name, SKU, department, or location")
        .toolbar {
            if session.canUpdateInventory {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAddItem = true } label: { Label("Add item", systemImage: "plus") }
                        .tourTarget(.inventoryAdd, guide: guide)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { scanEntry = true } label: { Image(systemName: "barcode.viewfinder") }
            }
        }
        .alert("Add a stock item", isPresented: $showAddItem) {
            Button("Open Add stock item") {
                openURL(AppConfig.baseURL.appendingPathComponent("inventory/new"))
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Sign in to the web portal if asked. Choose your store, enter the item details, and save. Then return to Inventory and pull down to refresh.")
        }
        .sheet(isPresented: $scanEntry) {
            ScanEntryView { code in
                search = session.inventory.first(where: { $0.matchesBarcode(code) })?.name ?? code
                scanEntry = false
            }
        }
        .refreshable { await session.loadWorkspace(storeId: session.selectedStoreId, quiet: true) }
    }
}

struct InventoryRow: View {
    @EnvironmentObject private var session: AppSession
    let item: InventoryItem

    var body: some View {
        HStack(spacing: 13) {
            ProductImage(item: item, size: 64)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).font(.body.weight(.semibold))
                Text([item.department, item.location].filter { !$0.isEmpty }.joined(separator: " • "))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 6) {
                    if item.nutrition != nil {
                        Label("Nutrition", systemImage: "leaf.fill")
                    }
                    if item.primaryImageURL != nil {
                        Label("Photo", systemImage: "photo.fill")
                    }
                }
                .font(.caption2.weight(.medium))
                .foregroundStyle(session.theme.accentColor)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(item.onHand.formattedQuantity).font(.headline.monospacedDigit())
                Text(item.unit).font(.caption).foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.04), radius: 8, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct InventoryDetailView: View {
    @EnvironmentObject private var session: AppSession
    let item: InventoryItem
    var guideStep: GuideStep? = nil
    @State private var nutritionAmount = 0.25
    private var isVariableMeasure: Bool {
        item.variableMeasure?.isVariableMeasure == true || ["pounds", "ounces", "grams"].contains(item.unit.lowercased())
    }
    private func grams(for amount: Double) -> Double {
        switch item.unit.lowercased() {
        case "pounds", "pound", "lb", "lbs": return amount * 453.59237
        case "ounces", "ounce", "oz": return amount * 28.349523125
        case "kilograms", "kilogram", "kg": return amount * 1_000
        default: return amount
        }
    }
    private func nutritionValue(_ value: Double?, multiplier: Double = 1, unit: String = "") -> String? {
        guard let value else { return nil }
        let scaled = value * multiplier
        let digits = unit == "mg" || unit.isEmpty ? 0 : 1
        return scaled.formatted(.number.precision(.fractionLength(digits))) + (unit.isEmpty ? "" : " \(unit)")
    }
    private var batches: [InventoryBatch] {
        session.batches
            .filter { $0.itemId == item.id && $0.remainingQuantity > 0 }
            .sorted {
                if $0.expirationDate.isEmpty { return false }
                if $1.expirationDate.isEmpty { return true }
                return $0.expirationDate < $1.expirationDate
            }
    }
    private var today: Date { Calendar.current.startOfDay(for: Date()) }
    private func parsedDate(_ value: String) -> Date? {
        if let date = ISO8601DateFormatter().date(from: value) { return date }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d, yyyy"
        return formatter.date(from: value)
    }
    private var nextDelivery: (label: String, date: Date)? {
        session.orders
            .filter { ["Submitted", "Auto-submitted", "Partially received"].contains($0.status) }
            .filter { order in order.lines.contains { $0.sku == item.sku || $0.itemName == item.name } }
            .compactMap { order in parsedDate(order.expectedArrival).map { (order.expectedArrival, $0) } }
            .sorted { $0.1 < $1.1 }
            .first
    }
    private var expiredQuantity: Double { batches.filter { parsedDate($0.expirationDate).map { $0 < today } == true }.reduce(0) { $0 + $1.remainingQuantity } }
    private var unknownQuantity: Double { batches.filter { parsedDate($0.expirationDate) == nil }.reduce(0) { $0 + $1.remainingQuantity } }
    private var usableQuantity: Double { batches.filter { parsedDate($0.expirationDate).map { $0 >= today } == true }.reduce(0) { $0 + $1.remainingQuantity } }
    private var expiringBeforeDelivery: Double {
        guard let delivery = nextDelivery else { return 0 }
        return batches.filter { batch in parsedDate(batch.expirationDate).map { $0 >= today && $0 <= delivery.date } == true }.reduce(0) { $0 + $1.remainingQuantity }
    }
    var body: some View {
        ScrollViewReader { scroll in
        List {
            Section {
                VStack(spacing: 10) {
                    Spacer()
                    ProductImage(item: item, size: 220)
                    Text(item.status)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(item.status == "Low" ? AppTheme.amber : session.theme.accentColor)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background((item.status == "Low" ? AppTheme.amber : session.theme.accentColor).opacity(0.12), in: Capsule())
                    Spacer()
                }
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    InventoryMetricBubble(title: "On hand", value: item.onHand.formattedQuantity, unit: item.unit, color: session.theme.accentColor)
                    InventoryMetricBubble(title: "Sales floor", value: item.frontStock.formattedQuantity, unit: item.unit, color: .green)
                    InventoryMetricBubble(title: "Backstock", value: item.backStock.formattedQuantity, unit: item.unit, color: .blue)
                    InventoryMetricBubble(title: "Par", value: item.par.formattedQuantity, unit: item.unit, color: .purple)
                    InventoryMetricBubble(title: "Reorder at", value: item.reorderPoint.formattedQuantity, unit: item.unit, color: .orange)
                }
                .padding(.vertical, 4)
                .id(GuideTarget.itemStock)
                .tourTarget(.itemStock)
            } header: { Text("Stock") }
            Section {
                ItemInfoRow(icon: "barcode", title: "SKU", value: item.sku)
                    .id(GuideTarget.itemDetails)
                    .tourTarget(.itemDetails)
                ItemInfoRow(icon: "square.grid.2x2", title: "Department", value: item.department)
                ItemInfoRow(icon: "tag", title: "Category", value: item.category)
                ItemInfoRow(icon: "mappin.and.ellipse", title: "Location", value: item.location)
                ItemInfoRow(icon: "truck.box", title: "Vendor", value: item.vendor)
                ItemInfoRow(icon: "calendar.badge.clock", title: "Expiration", value: item.expires ? "Tracked" : "Not tracked")
            } header: { Text("Item") }
            if item.expires {
                Section("Availability") {
                    LabeledContent("Total physical", value: batches.reduce(0) { $0 + $1.remainingQuantity }.formattedQuantity)
                    LabeledContent("Usable dated", value: usableQuantity.formattedQuantity)
                    LabeledContent("Expired", value: expiredQuantity.formattedQuantity)
                    LabeledContent("Unknown date", value: unknownQuantity.formattedQuantity)
                    if let nextDelivery {
                        LabeledContent("Expires by \(nextDelivery.label)", value: expiringBeforeDelivery.formattedQuantity)
                    } else {
                        LabeledContent("Before next delivery", value: "Delivery unknown")
                    }
                    Text("Expired stock stays in the physical total but is excluded from usable dated stock.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("Use first") {
                    if batches.isEmpty {
                        Text("Current stock predates batch tracking, so its expiration detail is unknown.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(batches) { batch in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("\(batch.remainingQuantity.formattedQuantity) \(batch.unit)")
                                    .font(.body.weight(.semibold))
                                Text(batch.expirationKnown && parsedDate(batch.expirationDate) != nil
                                     ? "\(parsedDate(batch.expirationDate)! < today ? "Expired" : "Expires") \(String(batch.expirationDate.prefix(10))) • \(batch.area == "front" ? "Sales floor" : "Backstock")"
                                     : "Expiration unknown • \(batch.area == "front" ? "Sales floor" : "Backstock")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            if let nutrition = item.nutrition {
                Section("Nutrition facts") {
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Per serving").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                Text(nutrition.servingSize.isEmpty ? "Declared serving" : nutrition.servingSize)
                                    .font(.subheadline.weight(.semibold))
                            }
                            Spacer()
                            if let calories = nutritionValue(nutrition.caloriesKcal) {
                                VStack(alignment: .trailing, spacing: 0) {
                                    Text(calories).font(.system(size: 34, weight: .bold, design: .rounded))
                                    Text("CALORIES").font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Text(nutrition.dataKind == "exact_product" ? "Exact barcode match" : nutrition.dataKind == "nutrition_label_ocr" ? "Read from package label" : nutrition.dataKind == "matched_product" ? "Matched product source" : "Representative product profile")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(nutrition.dataKind == "representative_product_type" ? AppTheme.amber : session.theme.accentColor)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background((nutrition.dataKind == "representative_product_type" ? AppTheme.amber : session.theme.accentColor).opacity(0.1), in: Capsule())
                        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 9) {
                            NutritionMetricBubble(title: "Total fat", value: nutritionValue(nutrition.fatG, unit: "g"), color: .orange)
                            NutritionMetricBubble(title: "Saturated fat", value: nutritionValue(nutrition.saturatedFatG, unit: "g"), color: .pink)
                            NutritionMetricBubble(title: "Carbohydrates", value: nutritionValue(nutrition.carbohydratesG, unit: "g"), color: .blue)
                            NutritionMetricBubble(title: "Fiber", value: nutritionValue(nutrition.fiberG, unit: "g"), color: .green)
                            NutritionMetricBubble(title: "Sugars", value: nutritionValue(nutrition.sugarsG, unit: "g"), color: .purple)
                            NutritionMetricBubble(title: "Protein", value: nutritionValue(nutrition.proteinG, unit: "g"), color: .teal)
                            NutritionMetricBubble(title: "Sodium", value: nutritionValue(nutrition.sodiumMg, unit: "mg"), color: .indigo)
                        }
                    }
                    .padding(.vertical, 4)
                    if !nutrition.ingredientsText.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Ingredients").font(.subheadline.weight(.semibold))
                            Text(nutrition.ingredientsText).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let url = URL(string: nutrition.sourceUrl), !nutrition.sourceUrl.isEmpty {
                        Link("Nutrition source", destination: url)
                    }
                    if nutrition.dataKind == "representative_product_type" {
                        Text("Representative values for this product type. Confirm against the supplier label when available.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if isVariableMeasure && nutrition.servingWeightGrams > 0 {
                    Section("Nutrition for cut weight") {
                        Stepper("Cut: \(nutritionAmount.formatted(.number.precision(.fractionLength(2)))) \(item.unit)", value: $nutritionAmount, in: 0.01...100, step: item.unit.lowercased() == "pounds" ? 0.05 : 0.25)
                        let servings = grams(for: nutritionAmount) / nutrition.servingWeightGrams
                        LabeledContent("Serving basis", value: nutrition.servingSize)
                        LabeledContent("Servings", value: servings.formatted(.number.precision(.fractionLength(2))))
                        if let value = nutritionValue(nutrition.caloriesKcal, multiplier: servings) { LabeledContent("Calories", value: value) }
                        if let value = nutritionValue(nutrition.fatG, multiplier: servings, unit: "g") { LabeledContent("Total fat", value: value) }
                        if let value = nutritionValue(nutrition.saturatedFatG, multiplier: servings, unit: "g") { LabeledContent("Saturated fat", value: value) }
                        if let value = nutritionValue(nutrition.carbohydratesG, multiplier: servings, unit: "g") { LabeledContent("Carbohydrates", value: value) }
                        if let value = nutritionValue(nutrition.fiberG, multiplier: servings, unit: "g") { LabeledContent("Fiber", value: value) }
                        if let value = nutritionValue(nutrition.sugarsG, multiplier: servings, unit: "g") { LabeledContent("Sugars", value: value) }
                        if let value = nutritionValue(nutrition.proteinG, multiplier: servings, unit: "g") { LabeledContent("Protein", value: value) }
                        if let value = nutritionValue(nutrition.sodiumMg, multiplier: servings, unit: "mg") { LabeledContent("Sodium", value: value) }
                    }
                }
            }
        }
        .navigationTitle(item.name)
        .task(id: guideStep) {
            guard guideStep == .itemStock || guideStep == .itemDetails else { return }
            await Task.yield()
            scroll.scrollTo(guideStep == .itemStock ? GuideTarget.itemStock : .itemDetails, anchor: .center)
        }
        .navigationBarTitleDisplayMode(.inline)
        }
    }
}

private struct ProductImage: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.displayScale) private var displayScale
    @State private var loaded: (request: ProductThumbnailRequest, image: UIImage)?
    let item: InventoryItem
    let size: CGFloat

    var body: some View {
        let request = item.primaryImageURL.map {
            ProductThumbnailRequest(url: $0, pixelSize: Int((size * displayScale).rounded(.up)))
        }
        Group {
            if let request, let loaded, loaded.request == request {
                Image(uiImage: loaded.image).resizable().scaledToFit().padding(size > 100 ? 10 : 4)
            } else {
                placeholder
            }
        }
        .task(id: request) {
            guard let request, loaded?.request != request else { return }
            guard let image = try? await ProductThumbnails.shared.load(request), !Task.isCancelled else { return }
            loaded = (request, image)
        }
        .frame(width: size, height: size)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: size > 100 ? 18 : 11, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: size > 100 ? 18 : 11, style: .continuous))
        .accessibilityLabel("Photo of \(item.name)")
    }

    private var placeholder: some View {
        Image(systemName: item.status == "Low" ? "exclamationmark.triangle.fill" : "shippingbox.fill")
            .font(.system(size: size > 100 ? 54 : 20))
            .foregroundStyle(item.status == "Low" ? AppTheme.amber : session.theme.accentColor)
    }
}

private struct ProductThumbnailRequest: Hashable, Sendable {
    let url: URL
    let pixelSize: Int
}

private actor ProductThumbnails {
    static let shared = ProductThumbnails()
    private let cache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.totalCostLimit = 12 * 1024 * 1024
        cache.countLimit = 120
        return cache
    }()

    func load(_ request: ProductThumbnailRequest) async throws -> UIImage? {
        let key = "\(request.pixelSize):\(request.url.absoluteString)" as NSString
        if let image = cache.object(forKey: key) { return image }
        let (data, response) = try await URLSession.shared.data(from: request.url)
        try Task.checkCancellation()
        if let image = cache.object(forKey: key) { return image }
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: request.pixelSize
        ]
        guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        let image = UIImage(cgImage: thumbnail)
        cache.setObject(image, forKey: key, cost: thumbnail.bytesPerRow * thumbnail.height)
        return image
    }
}

private struct NutritionMetricBubble: View {
    let title: String
    let value: String?
    let color: Color

    var body: some View {
        if let value {
            HStack(spacing: 8) {
                Circle().fill(color.opacity(0.18)).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                    Text(value).font(.subheadline.weight(.semibold).monospacedDigit())
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
    }
}

private struct InventoryMetricBubble: View {
    let title: String
    let value: String
    let unit: String
    let color: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.bold).monospacedDigit())
            Text(unit).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private struct ItemInfoRow: View {
    let icon: String
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 24).foregroundStyle(.secondary)
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value.isEmpty ? "—" : value).multilineTextAlignment(.trailing).lineLimit(2)
        }
        .font(.subheadline)
    }
}
