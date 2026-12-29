import SwiftUI

private let maximumBalance = Decimal(1_000_000_000_000)

private func inputString(_ decimal: Decimal) -> String {
    decimal.formatted(.number.grouping(.never).precision(.fractionLength(0...16)))
}

func inputDecimal(_ input: String) -> Decimal? {
    let text = input.trimmed
    let separator = Locale.current.decimalSeparator ?? "."
    var normalized = ""
    var separatorUsed = false
    var digitFound = false
    for character in text {
        if let digit = character.wholeNumberValue, digit < 10 {
            normalized += String(digit)
            digitFound = true
        } else if !separatorUsed && (String(character) == separator || character == ".") {
            normalized += "."
            separatorUsed = true
        } else if normalized.isEmpty && (character == "-" || character == "−") {
            normalized += "-"
        } else {
            return nil
        }
    }
    guard digitFound, normalized.count <= 28 else { return nil }
    return Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX"))
}

private func balance(_ input: String) -> Decimal? {
    guard let amount = inputDecimal(input),
          abs(amount) <= maximumBalance else { return nil }
    return amount
}

struct FlowEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: PortfolioStore
    @State private var validation: String?
    @State private var date: Date
    @State private var platform: String
    @State private var kind: FlowKind
    @State private var amount: String
    @State private var currency: Currency
    @State private var rates: EntryRates?
    @State private var isInternal: Bool
    @State private var afterAmount: String
    @State private var afterCurrency: Currency
    @State private var note: String

    let portfolio: Portfolio
    let existing: CashFlow?

    init(portfolio: Portfolio, existing: CashFlow?) {
        self.portfolio = portfolio
        self.existing = existing
        let date = existing?.date ?? Date().ledgerMinute
        _date = State(initialValue: date)
        _platform = State(initialValue: existing?.platform.platformKey ?? "")
        _kind = State(initialValue: existing?.kind ?? .deposit)
        _amount = State(initialValue: existing.map { inputString($0.money.amount) } ?? "")
        _currency = State(initialValue: existing?.money.currency ?? portfolio.currency)
        _rates = State(initialValue: existing.map { EntryRates(date: $0.date, rate: $0.rates) })
        _isInternal = State(initialValue: existing?.isInternal ?? false)
        _afterAmount = State(initialValue: existing?.valueAfterFlow.map { inputString($0.amount) } ?? "")
        _afterCurrency = State(initialValue: existing?.valueAfterFlow?.currency ?? portfolio.currency)
        _note = State(initialValue: existing?.note ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Transaction type", selection: $kind) {
                        ForEach(FlowKind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    PlatformPicker(selection: $platform)
                    TextField("Amount", text: $amount).keyboardType(.decimalPad)
                    Picker("Currency", selection: $currency) { CurrencyChoices() }
                    DatePicker("Date and time", selection: $date, in: ...Date())
                } header: {
                    Text("Transaction")
                }

                if let recorded = existing?.reportedAmounts, !recorded.isEmpty {
                    Section("Imported amounts") {
                        ForEach(Array(recorded.enumerated()), id: \.offset) { _, money in
                            LabeledContent(money.currency.rawValue) {
                                Text(money.amount.formatted(.number.precision(.fractionLength(2))))
                                    .monospacedDigit()
                            }
                        }
                    }
                }

                Section {
                    Toggle("Internal transfer", isOn: $isInternal)
                } footer: {
                    Text("Record a withdrawal from the source and a deposit to the destination. Transfers count toward each platform’s gain or loss and are excluded from portfolio returns and cash flow totals.")
                }

                ExchangeRateSection(date: date, saved: existing.map { EntryRates(date: $0.date, rate: $0.rates) },
                                    selected: $rates, fromSheet: existing?.reportedAmounts?.isEmpty == false)

                if !isInternal {
                    Section {
                        TextField("Value after transaction (optional)", text: $afterAmount)
                            .keyboardType(.decimalPad)
                        if !afterAmount.trimmed.isEmpty {
                            Picker("Valuation currency", selection: $afterCurrency) { CurrencyChoices() }
                        }
                    } header: {
                        Text("Portfolio valuation")
                    } footer: {
                        Text("Enter the total value across all tracked platforms immediately after this transaction to improve the time-weighted return.")
                    }
                }

                Section("Note") {
                    TextField("Optional", text: $note, axis: .vertical)
                        .lineLimit(2...4)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(existing == nil ? "New transaction" : "Edit transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).bold() }
            }
            .alert("Check transaction", isPresented: validationPresented) {
                Button("OK", role: .cancel) { validation = nil }
            } message: {
                Text(validation ?? "")
            }
        }
    }

    private var validationPresented: Binding<Bool> {
        Binding(get: { validation != nil }, set: { if !$0 { validation = nil } })
    }

    private func save() {
        guard let platformName = store.data.platformName(for: platform) else {
            validation = "Choose a platform for this transaction."
            return
        }
        guard let amount = balance(amount), amount > 0 else {
            validation = "Enter an amount greater than zero and no more than 1 trillion."
            return
        }
        guard let rates, rates.applies(to: date) else {
            validation = "Daily exchange rates are needed to save this entry."
            return
        }
        var mark: Money?
        if !isInternal, !afterAmount.trimmed.isEmpty {
            guard let after = balance(afterAmount), after >= 0 else {
                validation = "Enter a portfolio value between zero and 1 trillion."
                return
            }
            mark = Money(amount: after, currency: afterCurrency)
        }
        var flow = CashFlow(
            id: existing?.id ?? UUID(), date: date.ledgerMinute, platform: platformName,
            kind: kind, money: Money(amount: amount, currency: currency), rates: rates.estimate.rates,
            isInternal: isInternal, valueAfterFlow: mark, note: note.trimmed
        )
        flow.sheetImportID = existing?.sheetImportID
        if let existing, existing.money == flow.money && existing.rates == flow.rates {
            flow.reportedAmounts = existing.reportedAmounts
        }
        if store.save(flow, replacing: existing) { dismiss() }
    }
}

private struct PositionDraft: Identifiable {
    var id = UUID()
    var platform = ""
    var amount = ""
    var secondSubtotal = ""
    var currency: Currency
    var assetTypes = [AssetType.defaultID]
    var assetInputs: [String: String] = [:]
    var assetSelectionChanged: Date?
    var showsAllocation = false

    var usesSubtotals: Bool { platform == "okx" }

    var subtotals: PlatformValue.Subtotals? {
        guard usesSubtotals, let first = balance(amount), let second = balance(secondSubtotal) else { return nil }
        return PlatformValue.Subtotals(first: first, second: second)
    }

    var total: Decimal? {
        guard usesSubtotals, !secondSubtotal.trimmed.isEmpty else { return balance(amount) }
        guard let total = subtotals?.total, abs(total) <= maximumBalance else { return nil }
        return total
    }

    func allocation(for total: Decimal) throws -> [AssetAmount] {
        try AssetAmount.split(balance: total, types: assetTypes,
                              entered: assetTypes.dropLast().map { assetInputs[$0].flatMap(balance) })
    }

    mutating func selectAsset(_ id: String, enabled: Bool) {
        let old = assetTypes
        if enabled {
            if !assetTypes.contains(id) { assetTypes.append(id) }
        } else {
            assetTypes.removeAll { $0 == id }
            if assetTypes.isEmpty { assetTypes = [AssetType.defaultID] }
        }
        if old != assetTypes { assetSelectionChanged = Date() }
        showsAllocation = true
    }
}

struct SnapshotEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: PortfolioStore
    @State private var validation: String?
    @State private var date: Date
    @State private var positions: [PositionDraft]
    @State private var rates: EntryRates?
    @State private var managingAssets = false

    let portfolio: Portfolio
    let existing: Snapshot?

    init(portfolio: Portfolio, existing: Snapshot?) {
        self.portfolio = portfolio
        self.existing = existing
        let date = existing?.date ?? Date().ledgerMinute
        _date = State(initialValue: date)
        let previous = existing ?? portfolio.orderedSnapshots.last
        var rows: [PositionDraft] = previous?.positions.map { position in
            let platform = position.platform.platformKey
            let subtotals = platform == "okx" ? position.subtotals : nil
            let types = existing == nil ? portfolio.assetDefaults(for: platform) : position.allocation.map(\.typeID)
            let inputs = (position.assetAmounts ?? []).reduce(into: [String: String]()) { inputs, allocation in
                inputs[allocation.typeID] = inputString(allocation.amount)
            }
            return PositionDraft(id: position.id, platform: platform,
                                 amount: inputString(subtotals?.first ?? position.money.amount),
                                 secondSubtotal: subtotals.map { inputString($0.second) } ?? "",
                                 currency: position.money.currency, assetTypes: types, assetInputs: inputs)
        } ?? []
        if existing == nil {
            let used = Set(portfolio.flows.map { $0.platform.platformKey })
            let represented = Set(rows.map(\.platform))
            rows += portfolio.platforms.map(\.platformKey).filter { used.contains($0) && !represented.contains($0) }
                .map { PositionDraft(platform: $0, currency: portfolio.currency, assetTypes: portfolio.assetDefaults(for: $0)) }
        }
        _positions = State(initialValue: rows.isEmpty ? [PositionDraft(currency: portfolio.currency)] : rows)
        _rates = State(initialValue: existing.map { EntryRates(date: $0.date, rate: $0.rates) })
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Date and time", selection: $date, in: ...Date())
                }

                ForEach($positions) { $position in
                    let id = position.id
                    SnapshotPositionSection(position: $position, manageAssets: { managingAssets = true },
                                            remove: positions.count > 1 ? { positions.removeAll { $0.id == id } } : nil)
                }

                Section {
                    Button {
                        positions.append(PositionDraft(currency: portfolio.currency))
                    } label: {
                        Label("Add balance", systemImage: "plus.circle")
                    }
                } footer: {
                    Text("Review the balances as of this date. Add a row for each platform and currency you hold, including cash in the account.")
                }

                ExchangeRateSection(date: date, saved: existing.map { EntryRates(date: $0.date, rate: $0.rates) }, selected: $rates)
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(existing == nil ? "Take snapshot" : "Edit snapshot")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $managingAssets) { AssetTypeScreen() }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save", action: save).bold() }
            }
            .alert("Check snapshot", isPresented: Binding(
                get: { validation != nil },
                set: { if !$0 { validation = nil } }
            )) {
                Button("OK", role: .cancel) { validation = nil }
            } message: {
                Text(validation ?? "")
            }
        }
    }

    private func save() {
        var values: [PlatformValue] = []
        var editedDefaults: [String: (date: Date, types: [String])] = [:]
        for row in positions {
            guard let name = store.data.platformName(for: row.platform),
                  let amount = row.total else {
                validation = row.usesSubtotals
                    ? "Enter valid OKX subtotals with a combined balance between −1 trillion and 1 trillion. Subtotal 2 can be blank."
                    : "Enter a platform and a valid balance for each row. Use 0 for an empty account."
                return
            }
            guard !values.contains(where: {
                $0.platform.platformKey == row.platform && $0.money.currency == row.currency
            }) else {
                validation = "Combine balances for the same platform and currency into one row."
                return
            }
            do {
                let allocation = try row.allocation(for: amount)
                values.append(PlatformValue(id: row.id, platform: name, money: Money(amount: amount, currency: row.currency),
                                            subtotals: row.subtotals,
                                            assetAmounts: row.assetTypes == [AssetType.defaultID] ? nil : allocation))
            } catch {
                validation = "\(name): \(error.localizedDescription)"
                return
            }
            if let changed = row.assetSelectionChanged,
               editedDefaults[row.platform].map({ $0.date <= changed }) ?? true {
                editedDefaults[row.platform] = (changed, row.assetTypes)
            }
        }
        guard let rates, rates.applies(to: date) else {
            validation = "Daily exchange rates are needed to save this entry."
            return
        }
        let snapshot = Snapshot(id: existing?.id ?? UUID(), date: date.ledgerMinute, positions: values, rates: rates.estimate.rates)
        if store.save(snapshot, replacing: existing, remembering: editedDefaults.mapValues(\.types)) { dismiss() }
    }
}

private struct SnapshotPositionSection: View {
    @EnvironmentObject private var store: PortfolioStore
    @Binding var position: PositionDraft
    let manageAssets: () -> Void
    let remove: (() -> Void)?

    var body: some View {
        Section {
            PlatformPicker(selection: platformSelection)
            if position.usesSubtotals {
                TextField("Subtotal 1", text: $position.amount).keyboardType(.numbersAndPunctuation)
                TextField("Subtotal 2 (optional)", text: $position.secondSubtotal).keyboardType(.numbersAndPunctuation)
                HStack {
                    LabeledContent("Total", value: position.total.map(position.currency.format) ?? "—")
                        .monospacedDigit()
                    assetMenu
                }
            } else {
                HStack {
                    TextField("Balance", text: $position.amount).keyboardType(.numbersAndPunctuation)
                    assetMenu
                }
            }
            Picker("Currency", selection: $position.currency) { CurrencyChoices() }
            if position.showsAllocation || position.assetTypes != [AssetType.defaultID] {
                allocationFields
            }
            if let remove { Button("Remove balance", role: .destructive, action: remove) }
        } header: {
            Text(store.data.platformName(for: position.platform) ?? "Platform balance")
        }
    }

    private var platformSelection: Binding<String> {
        Binding(get: { position.platform }, set: { platform in
            guard position.platform != platform else { return }
            position.platform = platform
            position.assetTypes = store.data.assetDefaults(for: platform)
            position.assetInputs = [:]
            position.assetSelectionChanged = nil
            position.showsAllocation = false
        })
    }

    private var assetMenu: some View {
        Menu {
            ForEach(store.data.assetTypes.filter { !store.data.isAssetArchived($0.id) || position.assetTypes.contains($0.id) }) { asset in
                Toggle(asset.name, isOn: Binding(
                    get: { position.assetTypes.contains(asset.id) },
                    set: { position.selectAsset(asset.id, enabled: $0) }
                ))
                .menuActionDismissBehavior(.disabled)
            }
            Divider()
            Button("Manage asset types", systemImage: "gearshape", action: manageAssets)
        } label: {
            Image(systemName: "chart.pie")
                .font(.body.weight(.semibold))
                .frame(width: 32, height: 32)
                .background(Theme.accent.opacity(0.12), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Choose asset types")
        .accessibilityValue(position.assetTypes.map(assetName).joined(separator: ", "))
    }

    @ViewBuilder
    private var allocationFields: some View {
        let result = position.total.map { total in Result { try position.allocation(for: total) } }
        let auto = result.flatMap { try? $0.get().last }
        VStack(alignment: .leading, spacing: 3) {
            Text("Asset allocation").font(.subheadline.weight(.semibold)).accessibilityAddTraits(.isHeader)
            if position.assetSelectionChanged == nil, position.assetTypes != [AssetType.defaultID],
               position.assetTypes == store.data.assetDefaults(for: position.platform),
               let name = store.data.platformName(for: position.platform) {
                Text("Types remembered for \(name)").font(.caption).foregroundStyle(Theme.muted)
            }
        }
        ForEach(Array(position.assetTypes.dropLast()), id: \.self) { id in
            LabeledContent(assetName(id)) {
                TextField("0.00", text: Binding(
                    get: { position.assetInputs[id] ?? "" },
                    set: { position.assetInputs[id] = $0 }
                ))
                .keyboardType(.numbersAndPunctuation)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .accessibilityLabel("\(assetName(id)) amount")
            }
        }
        if let last = position.assetTypes.last {
            LabeledContent(assetName(last)) {
                HStack(spacing: 7) {
                    Text(auto?.amount.formattedAmount ?? "—").monospacedDigit()
                    Text("Auto")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Theme.accent.opacity(0.12), in: Capsule())
                }
            }
            .accessibilityHint("Fills the remaining balance")
        }
        if case .failure(let error)? = result, error as? AssetAmount.AllocationError == .exceedsBalance {
            Text(error.localizedDescription).font(.footnote).foregroundStyle(Theme.negative)
        }
        if !position.usesSubtotals {
            LabeledContent("Total", value: position.total.map(position.currency.format) ?? "—")
                .fontWeight(.semibold).monospacedDigit()
        }
    }

    private func assetName(_ id: String) -> String { store.data.assetType(for: id)?.name ?? "Asset type" }
}

private struct CurrencyChoices: View {
    var body: some View {
        ForEach(Currency.allCases) { Text($0.rawValue).tag($0) }
    }
}
