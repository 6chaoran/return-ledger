import Foundation

enum PortfolioFileError: Error {
    case unavailable
    case unsupported
    case downloading
    case conflict
    case changed(Portfolio?)
}

struct CloudLocation: Codable, Equatable {
    var name: String
    private var bookmark: Data
    private var isFile: Bool? = nil
    private var isICloud: Bool? = nil

    var title: String { isICloud == false ? "Files" : "iCloud Drive" }

    static func connect<T>(_ url: URL, isFile: Bool, _ action: (CloudLocation, PortfolioDocument) throws -> T) throws -> T {
        try withSecurityScope(at: url) {
            let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isUbiquitousItemKey])
            guard let isDirectory = values.isDirectory, isDirectory != isFile else {
                throw PortfolioFileError.unavailable
            }
            let inICloud = values.isUbiquitousItem == true
                || url.pathComponents.contains(where: { $0 == "com~apple~CloudDocs" || $0 == "iCloud Drive" })
            let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
            let location = CloudLocation(name: url.lastPathComponent == "com~apple~CloudDocs" ? "iCloud Drive" : url.lastPathComponent,
                                         bookmark: bookmark, isFile: isFile, isICloud: inICloud)
            return try action(location, location.document(at: url))
        }
    }

    func access<T>(_ action: (PortfolioDocument) throws -> T) throws -> T {
        var stale = false
        let url = try URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)
        return try Self.withSecurityScope(at: url) {
            try action(document(at: url))
        }
    }

    private func document(at url: URL) -> PortfolioDocument {
        let file = isFile == true
        return PortfolioDocument(url: file ? url : url.appending(path: "Return Ledger.json"),
                                 coordinated: true, canCreate: !file)
    }

    private static func withSecurityScope<T>(at url: URL, _ action: () throws -> T) throws -> T {
        guard url.startAccessingSecurityScopedResource() else { throw PortfolioFileError.unavailable }
        defer { url.stopAccessingSecurityScopedResource() }
        return try action()
    }
}

struct PortfolioDocument {
    let url: URL
    var coordinated = false
    var canCreate = true

    func read() throws -> Portfolio? {
        do {
            return try access(writing: false) { try read(at: $0) }
        } catch let error as CocoaError where coordinated && canCreate && (error.code == .fileReadUnknown || error.code == .fileReadNoSuchFile) {
            // A file coordinator can fail before invoking its accessor for a missing file.
            // Check the directory so a cloud placeholder is never treated as an empty folder.
            let exists = try access(at: url.deletingLastPathComponent(), writing: false) { folder in
                try containsCloudEntry(in: folder, named: url.lastPathComponent)
            }
            if !exists { return nil }
            throw error
        }
    }

    func save(_ portfolio: Portfolio, replacing expected: Portfolio?) throws {
        if !coordinated {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        }
        if coordinated && expected == nil && canCreate {
            try access(at: url.deletingLastPathComponent(), writing: true, replacing: false) { folder in
                let destination = folder.appending(path: url.lastPathComponent)
                guard try !containsCloudEntry(in: folder, named: url.lastPathComponent) else {
                    throw PortfolioFileError.conflict
                }
                try JSONEncoder().encode(portfolio).write(to: destination, options: .withoutOverwriting)
            }
            return
        }
        guard canCreate || expected != nil else { throw PortfolioFileError.unavailable }
        try access(writing: true) { destination in
            let current = try read(at: destination)
            guard current == expected else { throw PortfolioFileError.changed(current) }
            let options: Data.WritingOptions = coordinated ? .atomic : [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
            try JSONEncoder().encode(portfolio).write(to: destination, options: options)
        }
    }

    private func read(at url: URL) throws -> Portfolio? {
        if coordinated {
            if NSFileVersion.unresolvedConflictVersionsOfItem(at: url)?.isEmpty == false {
                throw PortfolioFileError.conflict
            }
            if let values = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey]),
               values.isUbiquitousItem == true, values.ubiquitousItemDownloadingStatus == .notDownloaded {
                try FileManager.default.startDownloadingUbiquitousItem(at: url)
                throw PortfolioFileError.downloading
            }
        }

        do {
            let data = try Data(contentsOf: url)
            let portfolio = try JSONDecoder().decode(Portfolio.self, from: data)
            guard Portfolio.supportedVersions.contains(portfolio.version) else { throw PortfolioFileError.unsupported }
            return portfolio
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            if coordinated, canCreate, try containsCloudEntry(in: url.deletingLastPathComponent(), named: url.lastPathComponent) {
                throw PortfolioFileError.downloading
            }
            return nil
        }
    }

    private func containsCloudEntry(in folder: URL, named name: String) throws -> Bool {
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return files.contains(name) || files.contains(".\(name).icloud")
    }

    private func access<T>(at item: URL? = nil, writing: Bool, replacing: Bool = true, _ action: (URL) throws -> T) throws -> T {
        let item = item ?? url
        guard coordinated else { return try action(item) }
        let coordinator = NSFileCoordinator()
        var coordinationError: NSError?
        var result: Result<T, Error>?
        if writing {
            coordinator.coordinate(writingItemAt: item, options: replacing ? .forReplacing : [], error: &coordinationError) { destination in
                result = Result { try action(destination) }
            }
        } else {
            coordinator.coordinate(readingItemAt: item, error: &coordinationError) { source in
                result = Result { try action(source) }
            }
        }
        if let coordinationError { throw coordinationError }
        guard let result else { throw PortfolioFileError.unavailable }
        return try result.get()
    }
}
