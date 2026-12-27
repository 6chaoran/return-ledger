import SwiftUI

struct LedgerScreen: View {
    @EnvironmentObject private var store: PortfolioStore
    @State private var filter: String?
    @State private var toDelete: CashFlow?
    @ScaledMetric(relativeTo: .caption) private var dateWidth: CGFloat = 66
    @Binding var hidesFinancialValues: Bool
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
                        PeekButton(isHidden: $hidesFinancialValues)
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
                VStack(spacing: 0) {
                    HStack(spacing: 9) {
                        HStack(spacing: 4) {
                            Text("Date")
                            Image(systemName: "chevron.down").font(.caption2)
                        }
                            .frame(width: min(dateWidth, 88), alignment: .leading)
                            .accessibilityLabel("Date, newest first")
                        Text("Platform")
                        Spacer()
                        Text("Amount (\(store.data.currency.rawValue))")
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    Divider()

                    List {
                        ForEach(flows) { flow in
                            Button { edit(flow) } label: { flowRow(flow) }
                                .buttonStyle(.plain)
                                .listRowBackground(Color.clear)
                                .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
                                .listRowSeparatorTint(Theme.border)
                                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                    Button("Delete", role: .destructive) { toDelete = flow }
                                }
                                .contextMenu {
                                    Button("Edit", systemImage: "pencil") { edit(flow) }
                                    Button("Delete", systemImage: "trash", role: .destructive) { toDelete = flow }
                                }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .contentMargins(.top, 0, for: .scrollContent)
                }
                .modifier(FrostedCard())
                .frame(maxWidth: 680)
                .padding(.horizontal, 20)
            }
        }
        .frame(maxWidth: .infinity)
        .background(Theme.canvasFill.ignoresSafeArea())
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
        let platform = store.data.platformName(for: flow.platform.platformKey) ?? flow.platform
        let direction = flow.isInternal ? "\(flow.kind.title), internal transfer" : flow.kind.title
        let date = flow.date.formatted(date: .abbreviated, time: .omitted)
        let amount = flow.signedValue(in: currency).formatted(.number.sign(strategy: .always()).precision(.fractionLength(2)))
        let color = flow.kind == .deposit ? Theme.positive : Theme.negative
        let compactDate = Date.FormatStyle().day().month(.abbreviated)
        let dateFormat = Calendar.current.isDate(flow.date, equalTo: .now, toGranularity: .year)
            ? compactDate : compactDate.year(.twoDigits)

        return HStack(spacing: 9) {
            Text(flow.date, format: dateFormat)
                .font(.caption)
                .foregroundStyle(Theme.muted)
                .minimumScaleFactor(0.72)
                .frame(width: min(dateWidth, 88), alignment: .leading)

            Image(systemName: flow.isInternal ? "arrow.left.arrow.right" : flow.kind.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 24, height: 24)
                .background(color.opacity(0.12), in: Circle())

            Text(platform)
                .font(.subheadline.weight(.semibold))
                .truncationMode(.tail)
                .frame(minWidth: 28, maxWidth: .infinity, alignment: .leading)

            FinancialText(value: amount, label: "Amount", isHidden: hidesFinancialValues)
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(hidesFinancialValues ? Theme.muted : color)
                .minimumScaleFactor(0.65)
                .layoutPriority(2)
        }
        .lineLimit(1)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(date), \(platform), \(direction)")
        .accessibilityValue(hidesFinancialValues ? "Amount hidden" : "\(currency.rawValue) \(amount)")
    }
}
