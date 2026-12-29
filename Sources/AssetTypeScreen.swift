import SwiftUI

struct AssetAvatar: View {
    let type: AssetType
    let data: Data?
    var size: CGFloat = 32

    var body: some View {
        LedgerAvatar(data: data, size: size, imageInset: 0) {
            if let builtIn = type.builtIn {
                BuiltInAssetIcon(asset: builtIn, size: size)
            } else {
                Image(systemName: "square.stack.3d.up")
                    .font(.system(size: size * 0.43, weight: .semibold))
                    .foregroundStyle(Theme.accent)
            }
        }
    }
}

private struct BuiltInAssetIcon: View {
    let asset: BuiltInAsset
    let size: CGFloat

    var body: some View {
        ZStack {
            LinearGradient(colors: [tint, tint.opacity(0.74)], startPoint: .bottomTrailing, endPoint: .topLeading)
            switch asset {
            case .stock:
                marks(isGold: false)
            case .usETFs, .sgETFs:
                Image(systemName: "square.stack.3d.up.fill")
                    .font(.system(size: size * 0.41, weight: .semibold))
                    .offset(y: size * 0.06)
                Image(systemName: asset == .usETFs ? "star.fill" : "moon.fill")
                    .font(.system(size: size * 0.21, weight: .semibold))
                    .offset(x: size * 0.25, y: -size * 0.24)
            case .gold:
                marks(isGold: true)
            case .crypto:
                Circle().fill(.white.opacity(0.14)).frame(width: size * 0.72)
                Image(systemName: "bitcoinsign")
                    .font(.system(size: size * 0.51, weight: .bold))
                    .rotationEffect(.degrees(12))
            }
        }
        .foregroundStyle(.white)
    }

    private var tint: Color {
        switch asset {
        case .stock: Color(red: 0.02, green: 0.39, blue: 0.40)
        case .usETFs: Color(red: 0.05, green: 0.23, blue: 0.43)
        case .sgETFs: Color(red: 0.77, green: 0.18, blue: 0.23)
        case .gold: Color(red: 0.60, green: 0.34, blue: 0.03)
        case .crypto: Color(red: 0.37, green: 0.19, blue: 0.66)
        }
    }

    private func marks(isGold: Bool) -> some View {
        Canvas { context, bounds in
            let unit = bounds.width / 100
            var mark = Path()
            if isGold {
                for (x, y) in [(34.0, 30.0), (16.0, 53.0), (52.0, 53.0)] {
                    mark.move(to: CGPoint(x: (x + 7) * unit, y: y * unit))
                    mark.addLine(to: CGPoint(x: (x + 25) * unit, y: y * unit))
                    mark.addLine(to: CGPoint(x: (x + 32) * unit, y: (y + 18) * unit))
                    mark.addLine(to: CGPoint(x: x * unit, y: (y + 18) * unit))
                    mark.closeSubpath()
                }
            } else {
                for (x, y) in [(22.0, 58.0), (38.0, 49.0), (54.0, 39.0), (70.0, 29.0)] {
                    mark.addRect(CGRect(x: x * unit, y: y * unit, width: 9 * unit, height: 19 * unit))
                    mark.addRect(CGRect(x: (x + 3.5) * unit, y: (y - 7) * unit, width: 2 * unit, height: 33 * unit))
                }
            }
            context.fill(mark, with: .color(isGold ? Color(red: 1, green: 0.81, blue: 0.28) : .white))
        }
    }
}

struct AssetTypeScreen: View {
    @EnvironmentObject private var store: PortfolioStore
    @State private var naming = false
    @State private var editing: AssetType?
    @State private var name = ""

    var body: some View {
        let types = store.data.assetTypes
        let archived = types.filter { store.data.isAssetArchived($0.id) }
        Form {
            Section {
                ForEach(types.filter { !store.data.isAssetArchived($0.id) }) { type in
                    NavigationLink {
                        AssetIconEditor(typeID: type.id)
                    } label: {
                        row(type)
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        if type.id != AssetType.defaultID {
                            Button("Archive", systemImage: "archivebox") { store.archiveAssetType(type.id, archived: true) }
                                .tint(.orange)
                        }
                        if type.builtIn == nil {
                            Button("Rename", systemImage: "pencil") { askForName(type) }.tint(Theme.accent)
                        }
                    }
                }
            } footer: {
                Text("Tap an asset type to change its icon.")
            }
            if !archived.isEmpty {
                Section {
                    ForEach(archived) { type in
                        HStack {
                            row(type)
                            Spacer(minLength: 4)
                            Button("Restore") { store.archiveAssetType(type.id, archived: false) }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Restore \(type.name)")
                        }
                    }
                } header: {
                    Text("Archived")
                } footer: {
                    Text("Archived types remain in saved snapshots.")
                }
            }
        }
        .navigationTitle("Manage asset types")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Add asset type", systemImage: "plus") { askForName(nil) }
            }
        }
        .alert(editing == nil ? "Add asset type" : "Rename asset type", isPresented: $naming) {
            TextField("Asset type name", text: $name).textInputAutocapitalization(.words)
            Button("Cancel", role: .cancel) {}
            Button(editing == nil ? "Add" : "Save") { _ = store.saveAssetType(named: name, replacing: editing) }
                .disabled(name.trimmed.isEmpty || name.trimmed.count > 80)
        }
    }

    private func askForName(_ type: AssetType?) {
        editing = type
        name = type?.name ?? ""
        naming = true
    }

    private func row(_ type: AssetType) -> some View {
        HStack(spacing: 10) {
            AssetAvatar(type: type, data: store.data.assetIcon(for: type.id))
            Text(type.name)
        }
    }
}

private struct AssetIconEditor: View {
    @EnvironmentObject private var store: PortfolioStore
    let typeID: String

    var body: some View {
        if let type = store.data.assetType(for: typeID) {
            let icon = store.data.assetIcon(for: typeID)
            LedgerIconEditor(title: "Asset icon", name: type.name, hasCustomIcon: icon != nil,
                             hasBuiltInIcon: type.builtIn != nil, changeIcon: { store.setAssetIcon($0, for: typeID) }) {
                AssetAvatar(type: type, data: icon, size: 56)
            }
        }
    }
}
