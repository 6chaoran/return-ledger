import SwiftUI

struct LedgerScreen: View {
    @EnvironmentObject private var store: PortfolioStore
    @State private var filter: String?
    @State private var toDelete: CashFlow?
    var add: () -> Void
    var edit: (CashFlow) -> Void

    private var flows: [CashFlow] {
        store.data.flows
            .filter { filter == nil || $0.platform.platformKey == filter }
            .sorted {
                if $0.date != $1.date { return $0.date > $1.date }
                return $0.platform.localizedStandardCompare($1.platform) == .orderedAscending
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 15) {
                PageHeader(title: "Transactions") {
                    CurrencyPicker()
                    AddButton(title: "Add transaction", action: add)
                }

                if !store.data.flows.isEmpty {
                    HStack {
                        Menu {
                            Picker("Platform", selection: $filter) {
                                Text("All platforms").tag(String?.none)
                                ForEach(store.data.platforms, id: \.self) { name in
                                    Text(name).tag(Optional(name.platformKey))
                                }
                            }
                        } label: {
                            Label(
                                store.data.platforms.first(where: { $0.platformKey == filter }) ?? "All platforms",
                                systemImage: "line.3.horizontal.decrease"
                            )
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                        }
                        Spacer()
                        Text("\(flows.count) \(flows.count == 1 ? "entry" : "entries")")
                            .font(.footnote)
                            .foregroundStyle(Theme.muted)
                    }
                }
            }
            .frame(maxWidth: 680)
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 9)

            if flows.isEmpty {
                EmptyPanel(
                    icon: "arrow.left.arrow.right",
                    title: "No transactions",
                    detail: filter == nil
                        ? "Add deposits and withdrawals to track how much you put into each platform."
                        : "Choose a different platform to see its transactions."
                )
                .frame(maxWidth: 680)
                .padding(20)
                Spacer()
            } else {
                List {
                    Section {
                        ForEach(flows) { flow in
                            Button { edit(flow) } label: { flowRow(flow) }
                                .buttonStyle(.plain)
                                .listRowBackground(Theme.card)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button("Delete", role: .destructive) { toDelete = flow }
                                }
                                .contextMenu {
                                    Button("Edit", systemImage: "pencil") { edit(flow) }
                                    Button("Delete", systemImage: "trash", role: .destructive) { toDelete = flow }
                                }
                        }
                    } header: {
                        HStack {
                            Text("Platform / date")
                            Spacer()
                            Text(store.data.currency.rawValue)
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.muted)
                        .textCase(nil)
                    }
                }
                .frame(maxWidth: 716)
                .listStyle(.insetGrouped)
                .scrollContentBackground(.hidden)
                .contentMargins(.top, 0, for: .scrollContent)
            }
        }
        .frame(maxWidth: .infinity)
        .background(Theme.canvas.ignoresSafeArea())
        .toolbarBackground(.visible, for: .tabBar)
        .toolbarBackground(Theme.card, for: .tabBar)
        .onChange(of: store.data.platforms) { _, platforms in
            if let filter, !platforms.contains(where: { $0.platformKey == filter }) { self.filter = nil }
        }
        .confirmationDialog("Delete transaction?", isPresented: Binding(
            get: { toDelete != nil },
            set: { if !$0 { toDelete = nil } }
        ), titleVisibility: .visible, presenting: toDelete) { flow in
            Button("Delete transaction", role: .destructive) { store.delete(flow) }
        } message: { _ in
            Text("The portfolio returns will be recalculated.")
        }
    }

    private func flowRow(_ flow: CashFlow) -> some View {
        let currency = store.data.currency
        let converted = flow.value(in: currency)
        let sign = flow.kind == .deposit ? "+" : "−"
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                flowIcon(flow)
                flowLabel(flow)
                Spacer(minLength: 0)
                flowAmount(flow, sign: sign, converted: converted, currency: currency)
            }
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    flowIcon(flow)
                    flowLabel(flow)
                }
                flowAmount(flow, sign: sign, converted: converted, currency: currency)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private func flowIcon(_ flow: CashFlow) -> some View {
        Image(systemName: flow.kind.icon)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(flow.kind == .deposit ? Theme.positive : Theme.negative)
            .frame(width: 34, height: 34)
            .background(Theme.canvas, in: Circle())
            .accessibilityHidden(true)
    }

    private func flowLabel(_ flow: CashFlow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(store.data.platformName(for: flow.platform.platformKey) ?? flow.platform).font(.subheadline.weight(.semibold))
            Text("\(flow.kind.title) · \(flow.date.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption)
                .foregroundStyle(Theme.muted)
            if flow.isInternal {
                Text("Internal transfer").font(.caption).foregroundStyle(Theme.muted)
            }
        }
    }

    private func flowAmount(_ flow: CashFlow, sign: String, converted: Decimal, currency: Currency) -> some View {
        let secondary = flow.money.currency == currency ? flow.reportedAmounts?.first : flow.money
        return VStack(alignment: .leading, spacing: 4) {
            Text("\(sign)\(currency.format(converted))")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
            if let secondary {
                Text(secondary.currency.format(secondary.amount))
                    .font(.caption)
                    .monospacedDigit()
                    .foregroundStyle(Theme.muted)
            }
        }
    }
}
