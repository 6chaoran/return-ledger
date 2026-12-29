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
        LedgerAvatar(data: data, size: size, imageInset: imageInset) {
            Image(systemName: "photo")
                .font(.system(size: size * 0.43))
                .foregroundStyle(Theme.muted)
        }
    }
}

struct LedgerAvatar<Fallback: View>: View {
    let data: Data?
    let size: CGFloat
    let imageInset: CGFloat
    @ViewBuilder var fallback: () -> Fallback

    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) {
                Image(uiImage: image).resizable().scaledToFit()
                    .padding(size * imageInset)
            } else {
                fallback()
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
    let platform: String

    var body: some View {
        let icon = store.data.platformIcon(for: platform)
        LedgerIconEditor(title: "Platform icon", name: platform, hasCustomIcon: icon != nil,
                         changeIcon: { store.setPlatformIcon($0, for: platform) }) {
            PlatformAvatar(data: icon, size: 56)
        }
    }
}

struct LedgerIconEditor<Preview: View>: View {
    @EnvironmentObject private var store: PortfolioStore
    @State private var photo: PhotosPickerItem?
    @State private var pickingFile = false
    @State private var pickedFile: URL?
    @State private var importTask: Task<Void, Never>?
    @State private var importError: String?

    let title: String
    let name: String
    let hasCustomIcon: Bool
    var hasBuiltInIcon = false
    let changeIcon: (Data?) -> Void
    @ViewBuilder var preview: () -> Preview

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    preview()
                    Text(name).font(.headline)
                }
            }
            Section(title) {
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Choose from Photos", systemImage: "photo.on.rectangle")
                }
                Button("Choose from Files", systemImage: "folder") { pickingFile = true }
                if hasCustomIcon {
                    if hasBuiltInIcon {
                        Button("Restore default icon", systemImage: "arrow.counterclockwise") { changeIcon(nil) }
                    } else {
                        Button("Remove icon", systemImage: "trash", role: .destructive) { changeIcon(nil) }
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
        .navigationTitle(title)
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
                changeIcon(icon)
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
