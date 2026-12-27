import ImageIO
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PlatformAvatar: View {
    let data: Data?
    var size: CGFloat = 28
    var imageInset: CGFloat = 0.08

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit()
                    .padding(size * imageInset)
            } else {
                Image(systemName: "photo")
                    .font(.system(size: size * 0.43))
                    .foregroundStyle(Theme.muted)
            }
        }
        .frame(width: size, height: size)
        .background(Theme.card)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.23))
        .accessibilityHidden(true)
    }
}

struct PlatformIconEditor: View {
    @EnvironmentObject private var store: PortfolioStore
    @State private var photo: PhotosPickerItem?
    @State private var pickingFile = false
    @State private var pickedFile: URL?
    @State private var importTask: Task<Void, Never>?
    @State private var importError: String?

    let platform: String

    var body: some View {
        let icon = store.data.platformIcon(for: platform)
        Form {
            Section {
                HStack(spacing: 14) {
                    PlatformAvatar(data: icon, size: 56)
                    Text(platform).font(.headline)
                }
            }
            Section("Platform icon") {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Choose from Photos", systemImage: "photo.on.rectangle")
                }
                Button("Choose from Files", systemImage: "folder") { pickingFile = true }
                if icon != nil {
                    Button("Remove icon", systemImage: "trash", role: .destructive) {
                        store.setPlatformIcon(nil, for: platform)
                    }
                }
            }
            .disabled(importTask != nil || store.storageIssue != nil)
            if importTask != nil {
                ProgressView("Preparing icon")
            }
            if let importError {
                Text(importError).font(.footnote).foregroundStyle(Theme.negative)
            }
        }
        .navigationTitle("Platform icon")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: photo) { _, selected in
            guard let selected else { return }
            photo = nil
            prepareIcon {
                guard let data = try await selected.loadTransferable(type: Data.self) else {
                    throw IconImage.Error.unreadable
                }
                return try await Task.detached { try IconImage.thumbnail(data) }.value
            }
        }
        .sheet(isPresented: $pickingFile, onDismiss: importFile) {
            DocumentPicker {
                UIDocumentPickerViewController(forOpeningContentTypes: [.image], asCopy: true)
            } onPick: { url in
                pickedFile = url
                pickingFile = false
            }
        }
        .onDisappear { importTask?.cancel() }
    }

    private func importFile() {
        guard let url = pickedFile else { return }
        pickedFile = nil
        prepareIcon {
            try await Task.detached { try IconImage.thumbnail(from: url) }.value
        }
    }

    private func prepareIcon(_ prepare: @escaping () async throws -> Data) {
        guard importTask == nil else { return }
        importError = nil
        importTask = Task {
            defer { importTask = nil }
            do {
                let icon = try await prepare()
                try Task.checkCancellation()
                store.setPlatformIcon(icon, for: platform)
            } catch {
                if !Task.isCancelled { importError = error.localizedDescription }
            }
        }
    }
}

enum IconImage {
    private static let maximumBytes = 24 * 1024 * 1024

    enum Error: LocalizedError {
        case unreadable
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .unreadable: "This image could not be read. Choose a PNG, JPEG, or HEIC image."
            case .tooLarge: "Choose an image smaller than 24 MB."
            }
        }
    }

    static func thumbnail(from url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try thumbnail(handle.read(upToCount: maximumBytes + 1) ?? Data())
    }

    static func thumbnail(_ data: Data) throws -> Data {
        guard data.count <= maximumBytes else { throw Error.tooLarge }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        let thumbnailOptions = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 256
        ] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions) else {
            throw Error.unreadable
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil) else {
            throw Error.unreadable
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw Error.unreadable }
        return output as Data
    }
}
