import SwiftUI

struct OverviewScreen: View {
    @EnvironmentObject private var store: PortfolioStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showMethods = false
    @State private var allocationPage = AllocationPage.platforms
    @Binding var hidesFinancialValues: Bool
    var addFlow: () -> Void
    var addSnapshot: () -> Void
    var showHistory: () -> Void
    var showSettings: () -> Void

    private var portfolio: Portfolio { store.data }
    private var currency: Currency { portfolio.currency }

    var body: some View {
        let latest = portfolio.orderedSnapshots.last
        let engine = PerformanceEngine(portfolio: portfolio, currency: currency)
        let result = latest.map { engine.performance(at: $0) }
        let platforms = latest.map { engine.platformGains(at: $0) } ?? []
        let cash = CashTotals(flows: portfolio.flows, currency: currency)

        CanvasPage {
            PageHeader(title: "Portfolio") {
                CurrencyPicker()
                Button(action: showSettings) {
                    Image(systemName: "gearshape")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(Theme.card, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.border))
                }
                .accessibilityLabel("Settings")
            }
            if let issue = store.storageIssue {
                Button(action: showSettings) {
                    Label(issue, systemImage: "exclamationmark.icloud")
                        .font(.footnote)
                        .multilineTextAlignment(.leading)
                        .foregroundStyle(Theme.negative)
                }
                .accessibilityHint("Opens storage settings")
            }
            balanceCard(latest: latest, result: result, showsSnapshotButton: platforms.isEmpty)

            if let latest {
                let pending = portfolio.flows.filter { !$0.isInternal && $0.date > latest.date }.count
                if pending > 0 {
                    Label(
                        pending == 1
                            ? "1 transaction is newer than your latest snapshot."
                            : "\(pending) transactions are newer than your latest snapshot.",
                        systemImage: "clock"
                    )
                    .font(.footnote)
                    .foregroundStyle(Theme.muted)
                }
            }

            if let latest, !platforms.isEmpty {
                allocationCards(platforms, snapshot: latest)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("Cash flow").font(.headline).accessibilityAddTraits(.isHeader)
                Panel {
                    amountRow("Deposits", value: cash.deposits)
                    Divider().padding(.horizontal, 16)
                    amountRow("Withdrawals", value: cash.withdrawals)
                    Divider().padding(.horizontal, 16)
                    amountRow("Net deposits", value: cash.net, emphasized: true)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Returns").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    Button { showMethods = true } label: {
                        Image(systemName: "info.circle")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("How returns are calculated")
                }
                Panel {
                    metricRow("Simple return", detail: "Since inception", rate: result?.simple)
                    Divider().padding(.horizontal, 16)
                    metricRow(
                        "Time-weighted",
                        detail: result?.timeWeighted?.estimated == true
                            ? "Estimated from valuations" : "Since inception",
                        rate: result?.timeWeighted?.rate
                    )
                    Divider().padding(.horizontal, 16)
                    metricRow("Money-weighted", detail: "Annualized XIRR", rate: result?.annualizedMoneyWeighted)
                }
            }

            if latest != nil {
                Button(action: showHistory) { Label("View snapshot history", systemImage: "chart.xyaxis.line") }
                    .font(.subheadline.weight(.semibold))
            }
        }
        .sheet(isPresented: $showMethods) { ReturnMethods() }
    }

    private func balanceCard(latest: Snapshot?, result: Performance?, showsSnapshotButton: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 24)
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Portfolio value")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Theme.heroMuted)
                Spacer()
                PeekButton(isHidden: $hidesFinancialValues, onHero: true)
            }

            FinancialText(value: result?.value.formattedAmount, label: "Portfolio value",
                          isHidden: hidesFinancialValues)
                .font(.system(.largeTitle, design: .serif, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.68)

            if let latest, let result {
                Text("As of \(latest.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote)
                    .foregroundStyle(Theme.heroMuted)
                if hidesFinancialValues || result.gain != nil {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            gainText(result.gain).fixedSize()
                            ReturnBadge(rate: result.simple, onHero: true).fixedSize()
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            gainText(result.gain)
                            ReturnBadge(rate: result.simple, onHero: true)
                        }
                    }
                }
            } else {
                Text("Save a snapshot to record what your investments are worth.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.heroMuted)
            }

            if showsSnapshotButton {
                snapshotButton.padding(.top, 4)
            }

            if portfolio.flows.isEmpty {
                Button(action: addFlow) { Label("Record a deposit", systemImage: "plus") }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.vertical, 7)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            shape.fill(Theme.portfolioFill)
                .overlay { shape.fill(Theme.portfolioHighlight) }
                .shadow(color: Theme.hero.opacity(0.23), radius: 10, x: 0, y: 5)
        }
        .overlay {
            shape.strokeBorder(Theme.portfolioRim, lineWidth: 1.6)
                .overlay { shape.inset(by: 3).strokeBorder(Color.white.opacity(0.13)) }
                .allowsHitTesting(false)
        }
    }

    private func gainText(_ gain: Decimal?) -> some View {
        let color = (gain ?? 0) < 0 ? Theme.heroNegative : Theme.heroPositive
        return FinancialText(value: gain.map { signedGain($0) }, label: "Gain or loss",
                             isHidden: hidesFinancialValues)
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(hidesFinancialValues ? Color.white : color)
    }

    private func allocationCards(_ platforms: [PlatformGain], snapshot: Snapshot) -> some View {
        let page = allocationPage
        let heading = Text(page.rawValue).font(.headline).accessibilityAddTraits(.isHeader)
        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    heading.fixedSize()
                    Spacer(minLength: 0)
                    snapshotButton.fixedSize()
                }
                VStack(alignment: .leading, spacing: 8) {
                    heading
                    snapshotButton
                }
            }
            Panel {
                ZStack(alignment: .top) {
                    PlatformBalancesPanel(platforms: platforms, icons: portfolio.platformIcons ?? [:],
                                          isHidden: hidesFinancialValues)
                        .opacity(page == .platforms ? 1 : 0)
                        .accessibilityHidden(page != .platforms)
                    AssetBalancesPanel(portfolio: portfolio, snapshot: snapshot, isHidden: hidesFinancialValues)
                        .opacity(page == .assets ? 1 : 0)
                        .accessibilityHidden(page != .assets)
                }
                .contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 20).onEnded { drag in
                    let horizontal = drag.translation.width
                    guard abs(horizontal) >= 40, abs(horizontal) > abs(drag.translation.height) else { return }
                    selectAllocationPage(horizontal < 0 ? .assets : .platforms)
                })
            }
            HStack(spacing: 0) {
                ForEach(AllocationPage.allCases, id: \.self) { choice in
                    Button {
                        selectAllocationPage(choice)
                    } label: {
                        Circle()
                            .fill(Theme.accent.opacity(choice == page ? 1 : 0.30))
                            .frame(width: 7, height: 7)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(choice.rawValue)
                    .accessibilityAddTraits(choice == page ? .isSelected : [])
                }
            }
            .frame(maxWidth: .infinity)
            if page == .platforms, !hidesFinancialValues, platforms.contains(where: { $0.gain == nil }) {
                Text(missingGainMessage).font(.footnote).foregroundStyle(Theme.muted)
            }
        }
    }

    private func selectAllocationPage(_ page: AllocationPage) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) { allocationPage = page }
    }

    private var snapshotButton: some View {
        Button(action: addSnapshot) {
            Label("Take snapshot", systemImage: "camera")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .foregroundStyle(Theme.hero)
                .background(Theme.snapshotButton, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func amountRow(_ title: String, value: Decimal, emphasized: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(emphasized ? Color.primary : Theme.muted)
            Spacer(minLength: 4)
            FinancialText(value: value.formattedAmount, label: title, isHidden: hidesFinancialValues)
                .fontWeight(emphasized ? .semibold : .medium)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .accessibilityElement(children: .combine)
    }

    private func metricRow(_ title: String, detail: String, rate: Double?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail).font(.footnote).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            FinancialText(value: rate.map { returnText($0) }, label: title, isHidden: false)
                .font(.headline.monospacedDigit())
                .foregroundStyle(returnColor(rate))
                .multilineTextAlignment(.trailing)
        }
        .padding(16)
        .accessibilityElement(children: .combine)
    }
}

private enum AllocationPage: String, CaseIterable {
    case platforms = "Platform balances"
    case assets = "Asset allocation"
}

private func signedGain(_ gain: Decimal, currency: Currency? = nil) -> String {
    (gain > 0 ? "+" : "") + (currency?.format(gain) ?? gain.formattedAmount)
}

private let missingGainMessage = "A platform needs a recorded deposit or incoming transfer to calculate gain or loss."

private struct ReturnBadge: View {
    let rate: Double?
    var onHero = false

    var body: some View {
        let color = returnColor(rate)
        let heroColor = (rate ?? 0) < 0 ? Theme.heroNegative : Theme.heroPositive
        let foreground = onHero ? heroColor : color
        FinancialText(value: rate.map { returnText($0) }, label: "Simple return", isHidden: false)
            .font(.footnote.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(foreground)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(foreground.opacity(onHero ? 0.16 : 0.12), in: Capsule())
    }
}

private struct PlatformBalancesPanel: View {
    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 64

    let platforms: [PlatformGain]
    let icons: [String: Data]
    let isHidden: Bool

    var body: some View {
        let allocation = AllocationShares(platforms.map(\.value))
        let entries = platforms.enumerated().sorted { first, second in
            if first.element.value != second.element.value { return first.element.value > second.element.value }
            return first.offset < second.offset
        }
        let showsIcons = platforms.contains { icons[$0.id] != nil }
        VStack(spacing: 0) {
            if let allocation {
                AllocationHeader(allocation: allocation, segments: entries.map { index, platform in
                    AllocationHeader.Segment(id: platform.id, color: color(at: index), share: allocation.share(of: platform.value))
                })
            }

            ForEach(entries, id: \.element.id) { index, platform in
                balanceRow(platform, index: index, allocation: allocation, showsIcons: showsIcons)
                if platform.id != entries.last?.element.id {
                    Divider().padding(.horizontal, 16)
                }
            }
        }
    }

    private func balanceRow(_ platform: PlatformGain, index: Int, allocation: AllocationShares?, showsIcons: Bool) -> some View {
        let balance = platform.value.formattedAmount
        let amount = platform.gain.map { signedGain($0) }
        let showsAllocationColor = allocation?.hasNegativeBalances == false
        let dot = AllocationDot(color: color(at: index))
        let identity = HStack(spacing: showsIcons ? 12 : 8) {
            if let icon = icons[platform.id] {
                PlatformAvatar(data: icon, size: iconSize, imageInset: 0)
                    .overlay(alignment: .bottomTrailing) {
                        if showsAllocationColor { dot }
                    }
            } else if showsAllocationColor {
                dot.frame(width: showsIcons ? iconSize : 16, height: showsIcons ? iconSize : 16)
            } else if showsIcons {
                Color.clear.frame(width: iconSize, height: iconSize)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(platform.platform).fontWeight(.semibold)
                if let allocation {
                    AllocationShare(value: allocation.share(of: platform.value))
                }
            }
        }
        let amounts = VStack(alignment: .trailing, spacing: 3) {
            FinancialText(value: balance, label: "Balance", isHidden: isHidden).fontWeight(.semibold)
            FinancialText(value: amount, label: "Gain or loss", isHidden: isHidden)
                .font(.footnote.weight(.medium))
                .foregroundStyle(returnColor(isHidden ? nil : platform.gain?.double))
            ReturnBadge(rate: platform.simpleReturn)
        }
        .monospacedDigit()
        .multilineTextAlignment(.trailing)

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: showsIcons ? .center : .top, spacing: 12) {
                identity.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                amounts.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 6) {
                identity
                amounts.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, showsIcons ? iconSize / 8 : 13)
        .accessibilityElement(children: .combine)
    }

    private func color(at index: Int) -> Color {
        Theme.allocationColors[index % Theme.allocationColors.count]
    }
}

private struct AssetBalancesPanel: View {
    private struct Entry: Identifiable {
        let type: AssetType
        let value: Decimal
        let color: Color
        var id: String { type.id }
    }

    @ScaledMetric(relativeTo: .subheadline) private var iconSize: CGFloat = 64
    let portfolio: Portfolio
    let snapshot: Snapshot
    let isHidden: Bool

    var body: some View {
        let entries = balances
        let allocation = AllocationShares(entries.map(\.value))
        VStack(spacing: 0) {
            if let allocation {
                AllocationHeader(allocation: allocation, segments: entries.map { asset in
                    AllocationHeader.Segment(id: asset.id, color: asset.color, share: allocation.share(of: asset.value))
                })
            }
            ForEach(entries) { asset in
                assetRow(asset, allocation: allocation)
                if asset.id != entries.last?.id { Divider().padding(.horizontal, 16) }
            }
        }
    }

    private var balances: [Entry] {
        let values = snapshot.assetValues(in: portfolio.currency)
        let types = portfolio.assetTypes
        let known = Set(types.map(\.id))
        let other = values.keys.filter { !known.contains($0) }.sorted().map { AssetType(id: $0, name: "Unknown asset") }
        let colorOrder = [2, 1, 0, 4, 3, 5]
        let colors = Theme.allocationColors
        return (types + other).enumerated().compactMap { index, type in
            let color = colors[colorOrder[index % colorOrder.count]]
            return values[type.id].map { Entry(type: type, value: $0, color: color) }
        }.sorted { $0.value > $1.value }
    }

    private func assetRow(_ asset: Entry, allocation: AllocationShares?) -> some View {
        let identity = HStack(spacing: 12) {
            AssetAvatar(type: asset.type, data: portfolio.assetIcon(for: asset.id), size: iconSize)
                .overlay(alignment: .bottomTrailing) {
                    if allocation?.hasNegativeBalances == false { AllocationDot(color: asset.color) }
                }
            VStack(alignment: .leading, spacing: 3) {
                Text(asset.type.name).fontWeight(.semibold)
                if let allocation { AllocationShare(value: allocation.share(of: asset.value)) }
            }
        }
        let amount = FinancialText(value: asset.value.formattedAmount, label: "Balance", isHidden: isHidden)
            .fontWeight(.semibold).monospacedDigit().multilineTextAlignment(.trailing)

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                identity.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                amount.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 6) {
                identity
                amount.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 16)
        .padding(.vertical, iconSize / 8)
        .accessibilityElement(children: .combine)
    }
}

private struct AllocationHeader: View {
    struct Segment: Identifiable {
        let id: String
        let color: Color
        let share: Decimal
    }

    let allocation: AllocationShares
    let segments: [Segment]

    var body: some View {
        Group {
            if allocation.hasNegativeBalances {
                Text("Shares include negative balances in the net total.")
                    .font(.footnote).foregroundStyle(Theme.muted)
            } else {
                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        ForEach(segments) { segment in
                            segment.color.frame(width: geometry.size.width * CGFloat(segment.share.double))
                        }
                    }
                    .clipShape(Capsule())
                }
                .frame(height: 16)
                .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        Divider().padding(.horizontal, 16)
    }
}

private struct AllocationDot: View {
    let color: Color

    var body: some View {
        Circle().fill(color)
            .overlay { Circle().strokeBorder(Theme.glassSurface) }
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

private struct AllocationShare: View {
    let value: Decimal

    var body: some View {
        FinancialText(value: value.formatted(.percent.precision(.fractionLength(0...2))),
                      label: "Allocation", isHidden: false)
            .font(.footnote.weight(.bold).monospacedDigit())
            .foregroundStyle(Theme.muted)
    }
}

struct PlatformGainPanel: View {
    let gains: [PlatformGain]
    let currency: Currency
    let isHidden: Bool

    var body: some View {
        Panel {
            ForEach(gains) { platform in
                let gain = platform.gain
                let amount = gain.map { signedGain($0, currency: currency) }
                LabeledContent {
                    FinancialText(value: amount, label: "Gain or loss", isHidden: isHidden)
                        .monospacedDigit()
                        .foregroundStyle(returnColor(isHidden ? nil : gain?.double))
                } label: {
                    Text(platform.platform)
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                if platform.id != gains.last?.id {
                    Divider().padding(.horizontal, 16)
                }
            }
        }
        if !isHidden && gains.contains(where: { $0.gain == nil }) {
            Text(missingGainMessage).font(.footnote).foregroundStyle(Theme.muted)
        }
    }
}

private struct ReturnMethods: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    explanation("Simple return",
                                "Gain or loss divided by total deposits. Gain or loss equals snapshot value plus withdrawals minus deposits.")
                    explanation("Platform gain or loss",
                                "Uses the platform’s balance and transactions through the snapshot. Transfers count as withdrawals from the source and deposits to the destination.")
                    explanation("Time-weighted return",
                                "Links returns between valuations. Enter the portfolio value after each external cash flow for exact results. With cash flows between valuations, the app links Modified Dietz estimates.")
                    explanation("Money-weighted return",
                                "Annualized XIRR weights deposits and withdrawals by when they happened. It needs activity across different dates and a single meaningful solution.")
                    explanation("Reporting currency",
                                "Every transaction and snapshot keeps its own exchange rates. Returns end at the selected snapshot and include changes in exchange rates in the selected currency.")
                }
                .frame(maxWidth: 540, alignment: .leading)
                .padding(22)
            }
            .navigationTitle("Return calculations")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    private func explanation(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            Text(detail).font(.body).foregroundStyle(Theme.muted)
        }
    }
}
