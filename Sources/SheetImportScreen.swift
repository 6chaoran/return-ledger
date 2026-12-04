import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SheetImportScreen: View {
    @EnvironmentObject private var store: PortfolioStore
    @State private var input = ""
    @State private var chooseFile = false
    @State private var pickedFile: URL?
    @State private var fileName: String?
    @State private var job: Task<Void, Never>?
    @State private var preview: ImportPreview?
    @State private var status: String?
    @State private var inputError: String?

    private struct ImportPreview {
        var flows: [CashFlow]
        var issues: [SheetImport.Issue]
        var duplicates: Int
    }

    var body: some View {
        Form {
            Section {
                Button("Choose CSV file", systemImage: "doc") { chooseFile = true }
                    .disabled(job != nil)
                if let fileName {
                    LabeledContent("Selected file", value: fileName)
                }
                if job != nil {
                    ProgressView("Preparing transactions")
                }
                if let inputError {
                    Label(inputError, systemImage: "exclamationmark.circle")
                        .foregroundStyle(Theme.negative)
                }
                if let status {
                    Label(status, systemImage: "checkmark.circle")
                }
            } header: {
                Text("Transaction sheet")
            } footer: {
                Text("Review the preview, then tap Import transactions to save the rows to your ledger.")
            }

            if let preview {
                Section("Import preview") {
                    LabeledContent("New transactions", value: String(preview.flows.count))
                    if preview.duplicates > 0 {
                        LabeledContent("Already imported", value: String(preview.duplicates))
                    }
                    if !preview.issues.isEmpty {
                        LabeledContent("Rows to review", value: String(preview.issues.count))
                    }
                    ForEach(preview.flows.prefix(5)) { flow in
                        LabeledContent {
                            Text(flow.money.currency.format(flow.money.amount)).monospacedDigit()
                        } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(store.data.platformName(for: flow.platform.platformKey) ?? flow.platform)
                                Text("\(flow.kind.title) · \(flow.date.formatted(date: .abbreviated, time: .omitted))")
                                    .font(.caption).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                    if !preview.flows.isEmpty {
                        Button(preview.issues.isEmpty ? "Import transactions" : "Import valid rows") {
                            if let count = store.importTransactions(preview.flows) {
                                self.preview = nil
                                status = "\(count) \(count == 1 ? "transaction" : "transactions") imported."
                            }
                        }
                    }
                }
                if !preview.issues.isEmpty {
                    Section("Rows to review") {
                        ForEach(preview.issues.prefix(12)) { issue in
                            Text("Row \(issue.row) · \(issue.message)")
                                .font(.footnote)
                        }
                        if preview.issues.count > 12 {
                            Text("\(preview.issues.count - 12) more rows need attention.")
                                .font(.footnote)
                        }
                    }
                }
            }

            Section("Paste spreadsheet cells") {
                TextEditor(text: $input)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(minHeight: 82, maxHeight: 150)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Paste spreadsheet cells")
                Button("Preview pasted data") { prepare() }
                    .disabled(input.trimmed.isEmpty || job != nil)
            }
        }
        .navigationTitle("Import from Google Sheets")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $chooseFile, onDismiss: finishPicking) {
            DocumentPicker {
                UIDocumentPickerViewController(
                    forOpeningContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText],
                    asCopy: true
                )
            } onPick: { url in
                pickedFile = url
                chooseFile = false
            }
        }
        .onDisappear { job?.cancel(); job = nil }
    }

    private func finishPicking() {
        guard let file = pickedFile else { return }
        pickedFile = nil
        prepare(file: file)
    }

    private func prepare(file: URL? = nil) {
        job?.cancel()
        preview = nil
        status = nil
        inputError = nil
        fileName = file?.lastPathComponent
        let text = input
        let imported = Set(store.data.flows.compactMap(\.sheetImportID))
        job = Task {
            do {
                let parsed = try await Task.detached(priority: .userInitiated) {
                    let source = try file.map(SheetImport.readFile) ?? text
                    return try SheetImport.parse(source, excluding: imported)
                }.value
                try Task.checkCancellation()
                let days = Set(parsed.rows.filter(\.requiresReference).map(\.day))
                let estimates = try await ExchangeRateService.shared.historicalEstimates(for: days)
                try Task.checkCancellation()
                var issues = parsed.issues
                let flows = parsed.rows.compactMap { row in
                    if let flow = row.flow(reference: estimates[row.day]) { return flow }
                    issues.append(.init(row: row.number, message: "No exchange-rate estimate for \(row.day). Check your connection and retry."))
                    return nil
                }
                preview = ImportPreview(flows: flows, issues: issues.sorted { $0.row < $1.row }, duplicates: parsed.duplicates)
                job = nil
            } catch {
                if !Task.isCancelled {
                    inputError = error.localizedDescription
                    job = nil
                }
            }
        }
    }
}
