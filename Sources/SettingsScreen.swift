import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SettingsScreen: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: PortfolioStore
    @State private var filesAction: PortfolioFileAction?
    @State private var picked: (URL, PortfolioFileAction)?
    @State private var temporaryExport: URL?
    @State private var confirmCloudPortfolio: CloudLocation?
    @State private var confirmReset = false
    @State private var resetText = ""
    @State private var resetComplete = false

    var body: some View {
        NavigationStack {
            Form {
                storageSection
                Section("Import") {
                    NavigationLink {
                        SheetImportScreen()
                    } label: {
                        Label("Import from Google Sheets", systemImage: "tablecells")
                    }
                }
                Section("Platforms") {
                    ForEach(store.data.platforms, id: \.self) { name in
                        NavigationLink {
                            PlatformIconEditor(platform: name)
                        } label: {
                            HStack(spacing: 10) {
                                PlatformAvatar(data: store.data.platformIcon(for: name))
                                Text(name)
                            }
                        }
                    }
                    AddPlatformButton()
                }
                Section("Assets") {
                    NavigationLink {
                        AssetTypeScreen()
                    } label: {
                        Label("Manage asset types", systemImage: "chart.pie")
                    }
                }
                resetSection
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .modifier(AddPlatformPrompt())
            .sheet(item: $filesAction, onDismiss: finishPicking) { action in
                DocumentPicker(makePicker: action.makePicker) { url in
                    if let url { picked = (url, action) }
                    filesAction = nil
                }
                .ignoresSafeArea()
            }
            .confirmationDialog("Open the existing portfolio?", isPresented: Binding(
                get: { confirmCloudPortfolio != nil },
                set: { if !$0 { confirmCloudPortfolio = nil } }
            ), titleVisibility: .visible, presenting: confirmCloudPortfolio) { location in
                Button("Open portfolio") { store.openCloud(location) }
            } message: { _ in
                Text("Your current portfolio will remain at its original location.")
            }
        }
    }

    private var storageSection: some View {
        Section {
            LabeledContent("Location", value: store.cloudLocation?.title ?? "On This Device")
            if let location = store.cloudLocation, location.name != location.title {
                LabeledContent("Connected to", value: location.name)
            }

            if let issue = store.storageIssue {
                Text(issue).foregroundStyle(Theme.negative).font(.footnote)
                Button("Retry storage access") { store.reload() }
            }

            if store.storageIssue == nil {
                Button("Save to iCloud Drive", systemImage: "icloud.and.arrow.up") {
                    if let file = store.makeExportFile() {
                        temporaryExport = file
                        filesAction = .export(file)
                    }
                }
            }
            Button("Open existing portfolio", systemImage: "doc") { filesAction = .open }
            Button("Connect iCloud Drive folder", systemImage: "folder") { filesAction = .folder }

            if store.cloudLocation != nil || store.storageIssue != nil {
                if store.storageIssue == nil {
                    Button("Copy to This Device", systemImage: "iphone") { store.useDevice(copyCloudPortfolio: true) }
                } else {
                    Button("Open on-device portfolio", systemImage: "iphone") { store.useDevice(copyCloudPortfolio: false) }
                }
            }
        } header: {
            Text("Data storage")
        } footer: {
            Text("In Files, choose iCloud Drive. Open the same Return Ledger.json on your other devices. A folder connection also gives the app access to create and replace its portfolio file.")
        }
    }

    private var resetSection: some View {
        Section {
            Button("Reset All Data", systemImage: "trash", role: .destructive) {
                resetText = ""
                confirmReset = true
            }
            .disabled(store.storageIssue != nil)
            if resetComplete { Label("Portfolio reset", systemImage: "checkmark.circle") }
        } footer: {
            Text("Deletes transactions, snapshots, custom platforms, asset settings, icons, and saved on-device copies. Separate exports and disconnected portfolios stay in Files.")
        }
        .alert("Reset all portfolio data?", isPresented: $confirmReset) {
            TextField("Type RESET to confirm", text: $resetText).textInputAutocapitalization(.characters)
            Button("Cancel", role: .cancel) {}
            Button("Reset All Data", role: .destructive) { resetComplete = store.resetPortfolio() }
                .disabled(resetText.trimmed != "RESET")
        } message: {
            Text("All records in the active portfolio will be permanently cleared, including its iCloud copy if connected.")
        }
    }

    private func finishPicking() {
        defer {
            if let temporaryExport { try? FileManager.default.removeItem(at: temporaryExport.deletingLastPathComponent()) }
            temporaryExport = nil
            picked = nil
        }
        guard let (url, action) = picked else { return }
        switch action {
        case .open:
            confirmCloudPortfolio = store.selectCloudLocation(url, isFile: true, exported: false)
        case .folder:
            confirmCloudPortfolio = store.selectCloudLocation(url, isFile: false, exported: false)
        case .export:
            confirmCloudPortfolio = store.selectCloudLocation(url, isFile: true, exported: true)
        }
    }
}

private enum PortfolioFileAction: Identifiable {
    case open
    case folder
    case export(URL)

    var id: String {
        switch self {
        case .open: "open"
        case .folder: "folder"
        case .export: "export"
        }
    }

    func makePicker() -> UIDocumentPickerViewController {
        switch self {
        case .open:
            UIDocumentPickerViewController(forOpeningContentTypes: [.json], asCopy: false)
        case .folder:
            UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        case .export(let file):
            UIDocumentPickerViewController(forExporting: [file], asCopy: false)
        }
    }
}

struct DocumentPicker: UIViewControllerRepresentable {
    let makePicker: () -> UIDocumentPickerViewController
    let onPick: (URL?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = makePicker()
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let onPick: (URL?) -> Void

        init(onPick: @escaping (URL?) -> Void) { self.onPick = onPick }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            onPick(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { onPick(nil) }
    }
}
