import SwiftUI

struct EntryRates {
    var day: String
    var estimate: RateEstimate

    init(date: Date, rate: ExchangeRates) {
        day = ExchangeRateService.day(for: date)
        estimate = RateEstimate(rates: rate)
    }

    init(day: String, estimate: RateEstimate) {
        self.day = day
        self.estimate = estimate
    }

    func applies(to date: Date) -> Bool {
        day == ExchangeRateService.day(for: date)
    }
}

struct ExchangeRateSection: View {
    let date: Date
    let saved: EntryRates?
    @Binding var selected: EntryRates?
    var fromSheet = false
    @State private var request = 0
    @State private var unavailable = false
    @State private var manual = false
    @State private var usd = ""
    @State private var cny = ""

    private struct Load: Hashable {
        var day: String
        var request: Int
    }

    var body: some View {
        let day = ExchangeRateService.day(for: date)
        let load = Load(day: day, request: request)
        let active = selected?.day == day ? selected?.estimate : nil

        Section {
            if let active {
                let rates = active.rates
                rateRow("1 USD in SGD", amount: rates.sgdPerUSD)
                rateRow("1 CNY in SGD", amount: rates.sgdPerCNY)
            } else if !unavailable && !manual {
                ProgressView("Fetching daily rates")
            }
            if saved?.day != day, unavailable || active?.isOfflineEstimate == true || manual {
                Button("Retry automatic rates") { request += 1 }
            }
            if unavailable && !manual && active == nil {
                Button("Enter rates manually") { manual = true }
            }
            if manual {
                TextField("1 USD in SGD", text: $usd).keyboardType(.decimalPad)
                TextField("1 CNY in SGD", text: $cny).keyboardType(.decimalPad)
                Button("Use these rates") { applyManualRates(for: day) }
                    .disabled(manualRates == nil)
            }
        } header: {
            Text("Exchange rates")
        } footer: {
            if fromSheet && saved?.day == day, let active {
                if let referenceDay = active.rates.referenceDay {
                    Text("Uses the amounts recorded in the sheet. Other currencies use ECB estimates from \(referenceDay).")
                } else {
                    Text("Uses the amounts recorded in the sheet.")
                }
            } else if let active, let referenceDay = active.rates.referenceDay {
                Text(active.isOfflineEstimate
                     ? "Cached ECB estimate from \(referenceDay). The rate service is unavailable."
                     : "ECB reference estimate from \(referenceDay) via Frankfurter.")
            } else if active != nil {
                Text("Manually saved rates for this entry.")
            } else if unavailable {
                Text("Daily rates are unavailable for this date. Retry or enter an estimate manually.")
            } else {
                Text("The rates are saved with this entry for SGD, USD and CNY conversions.")
            }
        }
        .task(id: load) { await loadRates(load) }
    }

    private func rateRow(_ title: String, amount: Decimal) -> some View {
        LabeledContent(title, value: amount.formatted(.number.precision(.fractionLength(4...6))))
            .monospacedDigit()
    }

    private var manualRates: ExchangeRates? {
        guard let usd = inputDecimal(usd), let cny = inputDecimal(cny),
              (Decimal(0.000001)...Decimal(1_000_000)).contains(usd),
              (Decimal(0.000001)...Decimal(1_000_000)).contains(cny) else { return nil }
        return ExchangeRates(sgdPerUSD: usd, sgdPerCNY: cny)
    }

    private func applyManualRates(for day: String) {
        guard let manualRates else { return }
        selected = EntryRates(day: day, estimate: RateEstimate(rates: manualRates))
        manual = false
        unavailable = false
    }

    @MainActor
    private func loadRates(_ load: Load) async {
        guard !Task.isCancelled else { return }
        manual = false
        unavailable = false
        usd = ""
        cny = ""
        if saved?.day == load.day {
            selected = saved
            return
        }
        if selected?.day != load.day { selected = nil }
        do {
            let estimate = try await ExchangeRateService.shared.estimate(for: load.day, refresh: load.request != 0)
            guard !Task.isCancelled else { return }
            selected = EntryRates(day: load.day, estimate: estimate)
        } catch {
            guard !Task.isCancelled else { return }
            unavailable = true
        }
    }
}

struct PlatformPicker: View {
    @EnvironmentObject private var store: PortfolioStore
    @Binding var selection: String

    var body: some View {
        LabeledContent("Platform") {
            Menu {
                Picker("Platform", selection: $selection) {
                    Text("Choose platform").tag("")
                    ForEach(store.data.platforms, id: \.self) { name in
                        Text(name).tag(name.platformKey)
                    }
                }
                Divider()
                AddPlatformButton()
            } label: {
                Label(store.data.platformName(for: selection) ?? "Choose platform", systemImage: "chevron.up.chevron.down")
                    .labelStyle(.titleAndIcon)
            }
        }
        .accessibilityElement(children: .contain)
        .modifier(AddPlatformPrompt { selection = $0.platformKey })
    }
}

struct AddPlatformButton: View {
    @Environment(\.requestPlatformName) private var requestName

    var body: some View {
        Button("Add platform", systemImage: "plus", action: requestName)
    }
}

private struct RequestPlatformNameKey: EnvironmentKey {
    static let defaultValue: () -> Void = {}
}

private extension EnvironmentValues {
    var requestPlatformName: () -> Void {
        get { self[RequestPlatformNameKey.self] }
        set { self[RequestPlatformNameKey.self] = newValue }
    }
}

struct AddPlatformPrompt: ViewModifier {
    @EnvironmentObject private var store: PortfolioStore
    @State private var show = false
    @State private var name = ""
    var added: (String) -> Void = { _ in }

    func body(content: Content) -> some View {
        content
            .environment(\.requestPlatformName, {
                name = ""
                show = true
            })
            .alert("Add platform", isPresented: $show) {
                TextField("Platform name", text: $name)
                    .textInputAutocapitalization(.words)
                Button("Cancel", role: .cancel) {}
                Button("Add") {
                    if let name = store.addPlatform(name) { added(name) }
                }
                .disabled(name.trimmed.isEmpty || name.trimmed.count > 80)
            } message: {
                Text("This platform will be available in transactions and snapshots.")
            }
    }
}
