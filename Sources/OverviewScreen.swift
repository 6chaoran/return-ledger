import SwiftUI

struct OverviewScreen: View {
    @EnvironmentObject private var store: PortfolioStore
    @State private var showMethods = false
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
            balanceCard(latest: latest, result: result)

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
                let gains = engine.platformGains(at: latest)
                if !gains.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Platform balances").font(.headline).accessibilityAddTraits(.isHeader)
                        PlatformGainPanel(gains: gains, currency: currency, showsBalance: true)
                    }
                }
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
                        detail: result?.timeWeighted?.estimated == true ? "Estimated from valuations" : "Since inception",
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

    private func balanceCard(latest: Snapshot?, result: Performance?) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("Portfolio value")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.heroMuted)

            Text(result.map { currency.format($0.value) } ?? "—")
                .font(.system(.largeTitle, design: .serif, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .lineLimit(2)
                .minimumScaleFactor(0.68)
                .accessibilityLabel(result.map { currency.format($0.value) } ?? "No valuation")

            if let latest, let result {
                Text("As of \(latest.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.footnote)
                    .foregroundStyle(Theme.heroMuted)
                if let gain = result.gain {
                    Divider().overlay(Theme.heroLine).padding(.vertical, 4)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            Text("Gain / loss").foregroundStyle(Theme.heroMuted)
                            Spacer()
                            Text(currency.format(gain)).foregroundStyle(.white).monospacedDigit()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Gain / loss").foregroundStyle(Theme.heroMuted)
                            Text(currency.format(gain)).foregroundStyle(.white).monospacedDigit()
                        }
                    }
                    .font(.subheadline.weight(.medium))
                    .accessibilityElement(children: .combine)
                }
            } else {
                Text("Save a snapshot to record what your investments are worth.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.heroMuted)
            }

            Button(action: addSnapshot) {
                Label("Take snapshot", systemImage: "camera")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 15)
                    .frame(minHeight: 44)
                    .foregroundStyle(Theme.hero)
                    .background(Color(uiColor: .init(red: 0.84, green: 0.94, blue: 0.84, alpha: 1)), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, 4)

            if portfolio.flows.isEmpty {
                Button(action: addFlow) { Label("Record a deposit", systemImage: "plus") }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.vertical, 7)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.hero, in: RoundedRectangle(cornerRadius: 22))
    }

    private func amountRow(_ title: String, value: Decimal, emphasized: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundStyle(emphasized ? Color.primary : Theme.muted)
            Spacer(minLength: 4)
            Text(currency.format(value))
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
            Text(returnText(rate))
                .font(.headline.monospacedDigit())
                .foregroundStyle(returnColor(rate))
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(rate == nil ? "Unavailable" : returnText(rate))
        }
        .padding(16)
        .accessibilityElement(children: .combine)
    }
}

struct PlatformGainPanel: View {
    let gains: [PlatformGain]
    let currency: Currency
    var showsBalance = false

    var body: some View {
        Panel {
            ForEach(gains) { platform in
                let gain = platform.gain
                let amount = gain.map { ($0 > 0 ? "+" : "") + currency.format($0) }
                VStack(alignment: .leading, spacing: 4) {
                    if showsBalance {
                        let balance = currency.format(platform.value)
                        LabeledContent(platform.platform) {
                            Text(balance)
                                .monospacedDigit()
                                .accessibilityLabel("Balance \(balance)")
                        }
                        .fontWeight(.semibold)
                    }
                    LabeledContent {
                        Text(amount ?? "—")
                            .monospacedDigit()
                            .foregroundStyle(returnColor(gain?.double))
                            .accessibilityLabel(amount ?? "Gain or loss unavailable")
                    } label: {
                        if showsBalance {
                            Text("Gain / loss").foregroundStyle(Theme.muted)
                        } else {
                            Text(platform.platform)
                        }
                    }
                    .font(showsBalance ? .caption.weight(.medium) : .subheadline.weight(.medium))
                }
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .accessibilityElement(children: .combine)
                if platform.id != gains.last?.id {
                    Divider().padding(.horizontal, 16)
                }
            }
        }
        if gains.contains(where: { $0.gain == nil }) {
            Text("A platform needs a recorded deposit or incoming transfer to calculate gain or loss.")
                .font(.footnote)
                .foregroundStyle(Theme.muted)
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
