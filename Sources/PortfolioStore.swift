import Foundation
import SwiftUI

@MainActor
final class PortfolioStore: ObservableObject {
    @Published private(set) var data = Portfolio()
    @Published private(set) var cloudLocation: CloudLocation?
    @Published private(set) var storageIssue: String?
    @Published var error: String?

    private let device: PortfolioDocument
    private let locationFile: URL
    private var persisted: Portfolio?
    private var readable = false

    init(file: URL = URL.applicationSupportDirectory
        .appending(path: "ReturnLedger", directoryHint: .isDirectory)
        .appending(path: "portfolio.json")) {
        device = PortfolioDocument(url: file)
        locationFile = file.deletingLastPathComponent().appending(path: "storage-location.json")
        reload()
    }

    func reload() {
        do {
            let selected = try configuredLocation()
            cloudLocation = selected
            if let selected {
                guard let current = try selected.access({ try $0.read() }) else {
                    throw PortfolioFileError.unavailable
                }
                use(current)
            } else {
                use(try device.read())
            }
        } catch {
            readable = false
            storageIssue = storageMessage(for: error)
        }
    }

    func selectCloudLocation(_ url: URL, isFile: Bool, exported: Bool) -> CloudLocation? {
        do {
            return try CloudLocation.connect(url, isFile: isFile) { location, document in
                if let current = try document.read() {
                    if data.hasRecords && current != persisted { return location }
                    try activate(location, portfolio: current)
                } else {
                    guard readable, !isFile else { throw PortfolioFileError.unavailable }
                    try document.save(data, replacing: nil)
                    try activate(location, portfolio: data)
                }
                return nil
            }
        } catch {
            self.error = exported
                ? "The copy was saved in Files. Use Open existing portfolio to connect that file for future updates."
                : storageMessage(for: error, assumingCloud: true)
            return nil
        }
    }

    func openCloud(_ location: CloudLocation) {
        do {
            guard let existing = try location.access({ try $0.read() }) else { throw PortfolioFileError.unavailable }
            try activate(location, portfolio: existing)
        } catch {
            self.error = storageMessage(for: error, assumingCloud: true)
        }
    }

    private func activate(_ location: CloudLocation, portfolio: Portfolio) throws {
        // Verify the saved bookmark will still provide access after relaunch.
        guard let current = try location.access({ try $0.read() }), current == portfolio else {
            throw PortfolioFileError.unavailable
        }
        try setConfiguredLocation(location)
        use(current)
    }

    func makeExportFile() -> URL? {
        guard readable else {
            error = storageIssue
            return nil
        }
        let directory = FileManager.default.temporaryDirectory.appending(path: "ReturnLedger-\(UUID().uuidString)")
        let url = directory.appending(path: "Return Ledger.json")
        do {
            try PortfolioDocument(url: url).save(data, replacing: nil)
            return url
        } catch {
            self.error = "The portfolio could not be prepared for Files."
            return nil
        }
    }

    func useDevice(copyCloudPortfolio: Bool) {
        do {
            if copyCloudPortfolio {
                guard let cloudLocation,
                      let cloud = try cloudLocation.access({ try $0.read() }) else {
                    throw PortfolioFileError.unavailable
                }
                let local = try device.read()
                if cloud != local {
                    if let local, local.hasRecords {
                        let backup = device.url.deletingLastPathComponent()
                            .appending(path: "portfolio-before-icloud-\(UUID().uuidString).json")
                        try PortfolioDocument(url: backup).save(local, replacing: nil)
                    }
                    try device.save(cloud, replacing: local)
                }
            }
            let local = try device.read()
            try setConfiguredLocation(nil)
            use(local)
        } catch {
            self.error = "The portfolio could not be switched to on-device storage. The current storage setting is still active."
        }
    }

    func importTransactions(_ flows: [CashFlow]) -> Int? {
        var imported = Set(data.flows.compactMap(\.sheetImportID))
        let newFlows = flows.filter { flow in
            guard let key = flow.sheetImportID else { return false }
            return imported.insert(key).inserted
        }
        guard !newFlows.isEmpty else { return 0 }
        let saved = update { portfolio in
            var names = Dictionary(uniqueKeysWithValues: portfolio.platforms.map { ($0.platformKey, $0) })
            for var flow in newFlows {
                let key = flow.platform.platformKey
                if let name = names[key] {
                    flow.platform = name
                } else {
                    portfolio.addPlatform(flow.platform)
                    names[key] = flow.platform
                }
                portfolio.flows.append(flow)
            }
        }
        return saved ? newFlows.count : nil
    }

    func resetPortfolio() -> Bool {
        guard update({ $0 = Portfolio() }) else { return false }
        do {
            let manager = FileManager.default
            let directory = device.url.deletingLastPathComponent()
            let files = try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            for file in files {
                if file.lastPathComponent.hasPrefix("portfolio-before-icloud-")
                    || (cloudLocation != nil && file.lastPathComponent == device.url.lastPathComponent) {
                    try manager.removeItem(at: file)
                }
            }
            return true
        } catch {
            self.error = "The active portfolio was reset. Some older on-device copies could not be removed. Retry Reset All Data to finish."
            return false
        }
    }

    func addPlatform(_ rawName: String) -> String? {
        let name = rawName.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty, name.count <= 80 else { return nil }
        if let existing = data.platformName(for: name.platformKey) { return existing }
        return update { $0.addPlatform(name) } ? name : nil
    }

    func setPlatformIcon(_ icon: Data?, for name: String) {
        guard data.platformName(for: name.platformKey) != nil else {
            error = "This platform is no longer in the current portfolio."
            return
        }
        guard icon != data.platformIcon(for: name) else { return }
        update { $0.setPlatformIcon(icon, for: name) }
    }

    func saveAssetType(named input: String, replacing type: AssetType? = nil) -> Bool {
        let name = AssetType.cleanName(input)
        guard !name.isEmpty, name.count <= 80 else { return false }
        if let type, type.builtIn != nil || data.assetType(for: type.id) != type {
            error = "This asset type has changed. Reopen it before editing."
            return false
        }
        guard !data.assetTypes.contains(where: {
            $0.id != type?.id && $0.name.compare(name, options: [.caseInsensitive, .widthInsensitive]) == .orderedSame
        }) else {
            error = "An asset type with this name already exists."
            return false
        }
        return update { $0.saveAssetType(AssetType(id: type?.id ?? UUID().uuidString, name: name)) }
    }

    func archiveAssetType(_ id: String, archived: Bool) {
        guard id != AssetType.defaultID, data.assetType(for: id) != nil else { return }
        update { $0.archiveAssetType(id, archived: archived) }
    }

    func setAssetIcon(_ icon: Data?, for id: String) {
        guard data.assetType(for: id) != nil else {
            error = "This asset type is no longer in the current portfolio."
            return
        }
        guard icon != data.assetIcon(for: id) else { return }
        update { $0.setAssetIcon(icon, for: id) }
    }

    func setCurrency(_ currency: Currency) {
        guard data.currency != currency else { return }
        update { $0.currency = currency }
    }

    func save(_ flow: CashFlow, replacing previous: CashFlow? = nil) -> Bool {
        guard data.platformName(for: flow.platform.platformKey) != nil else {
            error = "Choose a saved platform for this transaction."
            return false
        }
        return updateRecord(flow, replacing: previous, at: \.flows)
    }

    func save(_ snapshot: Snapshot, replacing previous: Snapshot? = nil,
              remembering assetTypes: [String: [String]] = [:]) -> Bool {
        guard snapshot.positions.allSatisfy({ data.platformName(for: $0.platform.platformKey) != nil }) else {
            error = "Choose a saved platform for each balance."
            return false
        }
        guard !data.snapshots.contains(where: { $0.id != snapshot.id && $0.date == snapshot.date }) else {
            error = "A snapshot already exists for this minute. Open it to update its balances."
            return false
        }
        let knownAssets = Set(data.assetTypes.map(\.id))
        guard snapshot.positions.allSatisfy({ position in
            position.allocation.allSatisfy { knownAssets.contains($0.typeID) }
        }) else {
            error = "An asset type is no longer available. Reopen this snapshot before editing."
            return false
        }
        return updateRecord(snapshot, replacing: previous, at: \.snapshots) { portfolio in
            for (platform, types) in assetTypes { portfolio.rememberAssetTypes(types, for: platform) }
        }
    }

    func delete(_ flow: CashFlow) {
        deleteRecord(flow, at: \.flows)
    }

    func delete(_ snapshot: Snapshot) {
        deleteRecord(snapshot, at: \.snapshots)
    }

    private func updateRecord<Record: Equatable & Identifiable>(
        _ record: Record, replacing previous: Record?, at keyPath: WritableKeyPath<Portfolio, [Record]>,
        alongside: (inout Portfolio) -> Void = { _ in }
    ) -> Bool {
        let index = data[keyPath: keyPath].firstIndex { $0.id == record.id }
        guard index.map({ data[keyPath: keyPath][$0] }) == previous else {
            error = "This entry has changed. Reopen it before saving."
            return false
        }
        return update {
            if let index {
                $0[keyPath: keyPath][index] = record
            } else {
                $0[keyPath: keyPath].append(record)
            }
            alongside(&$0)
        }
    }

    private func deleteRecord<Record: Equatable & Identifiable>(
        _ record: Record, at keyPath: WritableKeyPath<Portfolio, [Record]>
    ) {
        guard let index = data[keyPath: keyPath].firstIndex(of: record) else {
            error = "This entry has changed. Reopen it before deleting."
            return
        }
        update { $0[keyPath: keyPath].remove(at: index) }
    }

    @discardableResult
    private func update(_ edit: (inout Portfolio) -> Void) -> Bool {
        guard readable else {
            error = storageIssue ?? "The saved portfolio is unavailable. Check the storage setting."
            return false
        }
        var updated = data
        edit(&updated)
        updated.upgradeForAssetsIfNeeded()
        do {
            if let cloudLocation {
                try cloudLocation.access { try $0.save(updated, replacing: persisted) }
            } else {
                try device.save(updated, replacing: persisted)
            }
            use(updated)
            return true
        } catch PortfolioFileError.changed(let current) {
            if current == nil, cloudLocation != nil {
                storageIssue = "The iCloud portfolio file is missing. Reconnect the file in Settings."
                readable = false
                error = storageIssue
            } else {
                use(current)
                error = "The portfolio was updated while you were editing. Review the latest data and try again."
            }
        } catch {
            if cloudLocation != nil {
                storageIssue = storageMessage(for: error)
                readable = false
                self.error = storageIssue
            } else {
                self.error = "The change could not be saved. Try again when storage is available."
            }
        }
        return false
    }

    private func use(_ lastSaved: Portfolio?) {
        if let lastSaved {
            if data != lastSaved { data = lastSaved }
        } else if data != Portfolio() {
            data = Portfolio()
        }
        persisted = lastSaved
        storageIssue = nil
        readable = true
    }

    private func configuredLocation() throws -> CloudLocation? {
        do {
            return try JSONDecoder().decode(CloudLocation.self, from: Data(contentsOf: locationFile))
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private func setConfiguredLocation(_ folder: CloudLocation?) throws {
        if let folder {
            try FileManager.default.createDirectory(at: locationFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(folder).write(to: locationFile, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } else {
            do {
                try FileManager.default.removeItem(at: locationFile)
            } catch let error as CocoaError where error.code == .fileNoSuchFile {
                // The on-device location is already active.
            }
        }
        cloudLocation = folder
    }

    private func storageMessage(for error: Error, assumingCloud: Bool = false) -> String {
        switch error {
        case PortfolioFileError.downloading:
            return "iCloud is downloading the portfolio. Wait for the download, then try again."
        case PortfolioFileError.conflict:
            return "iCloud reports conflicting copies of Return Ledger.json. Saving is paused until the conflict is resolved."
        case PortfolioFileError.changed:
            return "Another copy of the portfolio was saved. Reopen it in Settings."
        default:
            if assumingCloud || cloudLocation != nil {
                return "Files did not grant access to the portfolio. Open it again in Settings, or choose a folder to grant access to its contents."
            }
            return "Your saved portfolio could not be opened. Check Settings before making changes."
        }
    }
}
