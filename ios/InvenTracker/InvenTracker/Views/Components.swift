import SwiftUI
import UIKit

struct StockQuantityInput: View {
    let title: String
    let unit: String
    @Binding var value: Double
    var minimum: Double = 0
    var maximum: Double = 100_000
    @State private var text = ""
    @FocusState private var focused: Bool

    private var valid: Bool { StockQuantityEntry.valid(value, minimum: minimum, maximum: maximum) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                Spacer()
                TextField("0", text: $text)
                    .focused($focused)
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .frame(minWidth: 90, maxWidth: 150)
                    .accessibilityLabel("\(title), \(unit)")
                    .accessibilityIdentifier("stock-quantity-\(title)")
                Text(unit).foregroundStyle(.secondary)
            }
            if !valid {
                Text("Enter \(minimum.formattedQuantity)–\(maximum.formattedQuantity) \(unit), with up to 3 decimal places.")
                    .font(.caption)
                    .foregroundStyle(AppTheme.danger)
            }
        }
        .onAppear { syncText() }
        .onChange(of: text) { _, next in value = StockQuantityEntry.parse(next) ?? .nan }
        .onChange(of: value) { _, _ in
            if value.isFinite, StockQuantityEntry.parse(text) != value { syncText() }
        }
        .toolbar {
            if focused {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { focused = false }
                }
            }
        }
    }

    private func syncText() {
        if value.isFinite { text = value.formatted(.number.grouping(.never).precision(.fractionLength(0...3))) }
    }
}

struct ScanEntryView: View {
    @EnvironmentObject private var session: AppSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let onSubmit: (String) -> Void
    @State private var code = ""
    @State private var isActive = false
    @StateObject private var scanner = BarcodeScannerService()

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                if scanner.isAuthorized {
                    ZStack {
                        CameraPreviewView(scanner: scanner)
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(.white.opacity(0.9), lineWidth: 2)
                            .padding(42)
                        if !scanner.isRunning {
                            ProgressView("Starting camera…")
                                .padding(14)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                    }
                    .frame(height: 370)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    VStack(spacing: 4) {
                        Text(scanner.isRunning ? "Ready to scan" : "Camera is starting")
                            .font(.headline)
                            .foregroundStyle(session.theme.textColor)
                        Text("Hold the barcode inside the frame.")
                            .font(.subheadline)
                            .foregroundStyle(session.theme.mutedColor)
                    }
                } else {
                    Image(systemName: "barcode.viewfinder")
                        .font(.system(size: 64, weight: .light))
                        .foregroundStyle(session.theme.accentColor)
                    Text(scanner.errorMessage ?? "Allow camera access to scan, or enter the SKU or barcode below.")
                        .multilineTextAlignment(.center).foregroundStyle(session.theme.mutedColor)
                    if scanner.permissionDenied {
                        Button("Open Camera Settings") {
                            guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                            UIApplication.shared.open(url)
                        }
                        .buttonStyle(.borderedProminent)
                    } else {
                        Button("Request Camera Access") { scanner.checkAuthorization() }
                            .buttonStyle(.borderedProminent)
                    }
                }

                if let error = scanner.errorMessage, scanner.isAuthorized {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(AppTheme.danger).multilineTextAlignment(.center)
                }

                HStack {
                    TextField("SKU or barcode", text: $code)
                        .textFieldStyle(.roundedBorder)
                        .keyboardType(.asciiCapable)
                        .textInputAutocapitalization(.never)
                    Button("Use code") { submit(code) }
                        .buttonStyle(.borderedProminent)
                        .disabled(code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(24)
            .background(session.theme.backgroundColor)
            .navigationTitle("Scan item")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .onAppear {
                isActive = true
                scanner.onCodeScanned = { submit($0) }
                scanner.checkAuthorization()
                if scenePhase == .active { scanner.startScanning() }
            }
            .onChange(of: scanner.isAuthorized) { _, allowed in
                if allowed && isActive && scenePhase == .active { scanner.startScanning() }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active && isActive {
                    scanner.checkAuthorization()
                    scanner.startScanning()
                } else {
                    scanner.stopScanning()
                }
            }
            .onDisappear {
                isActive = false
                scanner.stopScanning()
                scanner.onCodeScanned = nil
            }
        }
        .presentationDetents([.large])
    }

    private func submit(_ raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isActive, scenePhase == .active, !value.isEmpty else { return }
        isActive = false
        scanner.stopScanning()
        onSubmit(value)
        dismiss()
    }
}

struct TaskCameraPrompt: View {
    @EnvironmentObject private var session: AppSession
    let title: String
    let detail: String
    let scanTitle: String
    let onScan: () -> Void
    let onManual: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 13) {
                Image(systemName: "barcode.viewfinder")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(session.theme.buttonTextColor)
                    .frame(width: 42, height: 42)
                    .background(session.theme.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(session.theme.textColor)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(session.theme.mutedColor)
                }
            }

            HStack(spacing: 10) {
                Button(action: onScan) {
                    Label(scanTitle, systemImage: "camera.fill").frame(maxWidth: .infinity).padding(.vertical, 11)
                }
                .buttonStyle(.plain).font(.subheadline.weight(.semibold))
                .foregroundStyle(session.theme.buttonTextColor)
                .background(session.theme.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                Button(action: onManual) {
                    Label("Find item", systemImage: "magnifyingglass").frame(maxWidth: .infinity).padding(.vertical, 11)
                }
                .buttonStyle(.plain).font(.subheadline.weight(.semibold))
                .foregroundStyle(session.theme.textColor)
                .background(session.theme.controlBackgroundColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 10).stroke(session.theme.controlBorderColor) }
            }
        }
        .padding(13)
        .background(session.theme.backgroundSoftColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 14).stroke(session.theme.controlBorderColor) }
    }
}

extension Double {
    var formattedQuantity: String {
        formatted(.number.precision(.fractionLength(0...2)))
    }
}
