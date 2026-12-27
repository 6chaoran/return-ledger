import SwiftUI
import UIKit

@main
struct ReturnLedgerApp: App {
    @StateObject private var store = PortfolioStore()

    var body: some Scene {
        WindowGroup {
            PortfolioTabs()
                .environmentObject(store)
                .tint(Theme.accent)
        }
    }
}

private enum PortfolioTab: Hashable {
    case overview, ledger, history
}

private enum EditorRoute: Identifiable {
    case flow(CashFlow?)
    case snapshot(Snapshot?)
    case settings

    var id: String {
        switch self {
        case .flow(let flow): "flow-\(flow?.id.uuidString ?? "new")"
        case .snapshot(let snapshot): "snapshot-\(snapshot?.id.uuidString ?? "new")"
        case .settings: "settings"
        }
    }
}

private struct PortfolioTabs: View {
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var store: PortfolioStore
    @AppStorage("hideFinancialValues") private var hidesFinancialValues = false
    @State private var tab = PortfolioTab.overview
    @State private var editor: EditorRoute?

    var body: some View {
        TabView(selection: $tab) {
            OverviewScreen(
                hidesFinancialValues: $hidesFinancialValues,
                addFlow: { editor = .flow(nil) },
                addSnapshot: { editor = .snapshot(nil) },
                showHistory: { tab = .history },
                showSettings: { editor = .settings }
            )
            .tabItem { Label("Overview", systemImage: "chart.pie") }
            .tag(PortfolioTab.overview)

            LedgerScreen(
                hidesFinancialValues: $hidesFinancialValues,
                add: { editor = .flow(nil) },
                edit: { editor = .flow($0) }
            )
            .tabItem { Label("Ledger", systemImage: "list.bullet.rectangle") }
            .tag(PortfolioTab.ledger)

            HistoryScreen(
                hidesFinancialValues: $hidesFinancialValues,
                add: { editor = .snapshot(nil) },
                edit: { editor = .snapshot($0) }
            )
            .tabItem { Label("History", systemImage: "chart.xyaxis.line") }
            .tag(PortfolioTab.history)
        }
        .sheet(item: $editor) { route in
            switch route {
            case .flow(.some(_)) where hidesFinancialValues, .snapshot(_) where hidesFinancialValues:
                NavigationStack {
                    ContentUnavailableView {
                        Label("Values hidden", systemImage: "eye.slash")
                    } description: {
                        Text("Show financial values to open this entry.")
                    } actions: {
                        Button("Show values") { hidesFinancialValues = false }
                            .buttonStyle(.borderedProminent)
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editor = nil } }
                    }
                }
            case .flow(let flow):
                FlowEditor(portfolio: store.data, existing: flow)
                    .modifier(StoreAlert())
            case .snapshot(let snapshot):
                SnapshotEditor(portfolio: store.data, existing: snapshot)
                    .modifier(StoreAlert())
            case .settings:
                SettingsScreen()
                    .modifier(StoreAlert())
            }
        }
        .modifier(StoreAlert(enabled: editor == nil))
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            store.reload()
            _ = try? await ExchangeRateService.shared.estimate(for: ExchangeRateService.day(for: .now))
        }
    }
}

struct StoreAlert: ViewModifier {
    @EnvironmentObject private var store: PortfolioStore
    var enabled = true

    func body(content: Content) -> some View {
        content.alert("Return Ledger", isPresented: Binding(
            get: { enabled && store.error != nil },
            set: { if !$0 && enabled { store.error = nil } }
        )) {
            Button("OK", role: .cancel) { store.error = nil }
        } message: {
            Text(store.error ?? "")
        }
    }
}

enum Theme {
    static let canvas = adaptive(light: 0xDDEAE2, dark: 0x0D1511)
    static let card = adaptive(light: 0xFFFFFF, dark: 0x18251F)
    static let border = adaptive(light: 0xDDE5DC, dark: 0x344840)
    static let muted = adaptive(light: 0x505D54, dark: 0xB5C1B8)
    static let accent = adaptive(light: 0x286044, dark: 0x9BDBB0)
    static let positive = adaptive(light: 0x256342, dark: 0xA1DAB2)
    static let negative = adaptive(light: 0x9D3B30, dark: 0xFFB0A3)
    static let hero = Color(uiColor: color(0x172F25))
    static let heroMuted = Color(uiColor: color(0xB9D0BF))
    static let heroPositive = Color(uiColor: color(0xB5EBC7))
    static let heroNegative = Color(uiColor: color(0xFFB5AC))
    static let snapshotButton = adaptive(light: 0xDCEFE1, dark: 0xBEE8CA)
    static let canvasFill = LinearGradient(
        stops: [
            .init(color: adaptive(light: 0xC9E0D4, dark: 0x162A20), location: 0),
            .init(color: canvas, location: 0.70)
        ],
        startPoint: .topTrailing, endPoint: .bottomLeading
    )
    static let portfolioFill = LinearGradient(
        colors: [Color(uiColor: color(0x174F39)), Color(uiColor: color(0x092D20)), Color(uiColor: color(0x093F2D))],
        startPoint: .top, endPoint: .bottomTrailing
    )
    static let portfolioHighlight = RadialGradient(
        colors: [Color(uiColor: color(0x7EF9B3)).opacity(0.68), heroPositive.opacity(0.13), .clear],
        center: UnitPoint(x: 0.37, y: -0.18), startRadius: 0, endRadius: 150
    )
    static let portfolioRim = LinearGradient(
        stops: [
            .init(color: heroPositive.opacity(0.94), location: 0),
            .init(color: heroPositive.opacity(0.32), location: 0.37),
            .init(color: heroPositive.opacity(0.16), location: 0.69),
            .init(color: heroPositive.opacity(0.78), location: 1)
        ],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
    static let glassSurface = adaptive(light: 0xFAFCF9, dark: 0x29392F)
    static let glassRim = LinearGradient(
        colors: [adaptive(light: 0xFFFFFF, dark: 0x719C87), adaptive(light: 0xAECFBE, dark: 0x31483E)],
        startPoint: .topTrailing, endPoint: .bottomLeading
    )
    static let allocationColors = [
        adaptive(light: 0x77BF98, dark: 0xB6E9C4),
        adaptive(light: 0x278258, dark: 0x55C78E),
        adaptive(light: 0x237A91, dark: 0x54B9CB),
        adaptive(light: 0x6D62A2, dark: 0xA99BDE),
        adaptive(light: 0xA0702C, dark: 0xDAB278),
        adaptive(light: 0xA25580, dark: 0xD797B9)
    ]

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in color(traits.userInterfaceStyle == .dark ? dark : light) })
    }

    private static func color(_ hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 255) / 255,
            green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255,
            alpha: 1
        )
    }
}

struct CanvasPage<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) { content }
                .frame(maxWidth: 680)
                .padding(.horizontal, 20)
                .padding(.top, 18)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
        }
        .background(Theme.canvasFill.ignoresSafeArea())
        .toolbarBackground(.visible, for: .tabBar)
        .toolbarBackground(Theme.card, for: .tabBar)
    }
}

struct PageHeader<Control: View>: View {
    var title: String
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.system(.largeTitle, design: .serif, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            control
        }
    }
}

struct CurrencyPicker: View {
    @EnvironmentObject private var store: PortfolioStore

    var body: some View {
        Menu {
            Picker("Display currency", selection: Binding(
                get: { store.data.currency },
                set: { store.setCurrency($0) }
            )) {
                ForEach(Currency.allCases) { Text($0.rawValue).tag($0) }
            }
        } label: {
            HStack(spacing: 5) {
                Text(store.data.currency.rawValue).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down").font(.caption2.weight(.bold)).accessibilityHidden(true)
            }
            .padding(.horizontal, 13)
            .frame(minHeight: 44)
            .background(Theme.card, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.border))
        }
        .accessibilityLabel("Display currency")
        .accessibilityValue(store.data.currency.rawValue)
    }
}

struct AddButton: View {
    var title: String
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "plus")
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Theme.hero, in: Circle())
        }
        .accessibilityLabel(title)
    }
}

struct PeekButton: View {
    @Binding var isHidden: Bool
    var onHero = false

    var body: some View {
        Button { isHidden.toggle() } label: {
            Image(systemName: isHidden ? "eye.slash" : "eye")
                .font(.body.weight(.semibold))
                .foregroundStyle(onHero ? Color.white : Theme.accent)
                .frame(width: 44, height: 44)
                .background(onHero ? Color.white.opacity(0.14) : Theme.glassSurface, in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isHidden ? "Show amounts" : "Hide amounts")
    }
}

struct FinancialText: View {
    let value: String?
    let label: String
    let isHidden: Bool
    var body: some View {
        Text(isHidden ? "******" : value ?? "—")
            .accessibilityLabel(label)
            .accessibilityValue(isHidden ? "Hidden" : value ?? "Unavailable")
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .modifier(FrostedCard())
    }
}

struct FrostedCard: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18)
        return content
            .background {
                if reduceTransparency {
                    shape.fill(Theme.glassSurface)
                } else {
                    shape.fill(.thinMaterial).overlay { shape.fill(Theme.glassSurface.opacity(0.72)) }
                }
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.glassRim).allowsHitTesting(false))
    }
}

struct EmptyPanel: View {
    var icon: String
    var title: String
    var detail: String

    var body: some View {
        Panel {
            VStack(alignment: .leading, spacing: 9) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(Theme.accent)
                    .accessibilityHidden(true)
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(Theme.muted)
            }
            .padding(18)
        }
    }
}

func returnText(_ rate: Double?) -> String {
    guard let rate, rate.isFinite else { return "—" }
    if abs(rate) >= 10 {
        return (rate * 100).formatted(.number.notation(.scientific).precision(.significantDigits(3))) + "%"
    }
    let normalized = abs(rate) < 0.00005 ? 0 : rate
    return normalized.formatted(.percent.precision(.fractionLength(2)).sign(strategy: normalized == 0 ? .automatic : .always()))
}

func returnColor(_ rate: Double?) -> Color {
    guard let rate, abs(rate) >= 0.00005 else { return Theme.muted }
    return rate > 0 ? Theme.positive : Theme.negative
}
