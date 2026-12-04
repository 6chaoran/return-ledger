import SwiftUI
import UniformTypeIdentifiers

struct SheetImportScreen: View {
    @EnvironmentObject private var store: PortfolioStore
    @State private var input = ""
    @State private var chooseFile = false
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
                TextEditor(text: $input)
                    .font(.system(.footnote, design: .monospaced))
                    .frame(minHeight: 82, maxHeight: 150)
                    .autocorrectionDisabled()
                    .accessibilityLabel("Paste spreadsheet cells")
                Button("Preview pasted data", action: prepare)
                    .disabled(input.trimmed.isEmpty || job != nil)
            } header: {
                Text("Transaction sheet")
            } footer: {
                Text("Choose the Transaction tab in Google Sheets and download it as a CSV, or copy the cells including the header and paste them above. Date, Invest, SGD in and USD are supported. Negative amounts, SGD out, or a Type column identify withdrawals.")
            }

            if job != nil {
                Section { ProgressView("Preparing transactions") }
            }

            if let status {
                Section { Label(status, systemImage: "checkmark.circle") }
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
        }
        .navigationTitle("Import from Google Sheets")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $chooseFile, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText]) { result in
            do {
                let file = try result.get()
                let scoped = file.startAccessingSecurityScopedResource()
                defer { if scoped { file.stopAccessingSecurityScopedResource() } }
                let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize
                if let size, size > 5_000_000 { throw SheetImport.InputError.fileTooLarge }
                input = try String(contentsOf: file, encoding: .utf8)
                prepare()
            } catch {
                inputError = error.localizedDescription
            }
        }
        .alert("Import transactions", isPresented: Binding(
            get: { inputError != nil },
            set: { if !$0 { inputError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(inputError ?? "")
        }
        .onDisappear { job?.cancel(); job = nil }
    }

    private func prepare() {
        job?.cancel()
        preview = nil
        status = nil
        let text = input
        let imported = Set(store.data.flows.compactMap(\.sheetImportID))
        job = Task {
            do {
                let parsed = try await Task.detached(priority: .userInitiated) {
                    try SheetImport.parse(text, excluding: imported)
                }.value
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
