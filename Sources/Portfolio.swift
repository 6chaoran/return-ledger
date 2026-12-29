import Foundation

enum Currency: String, Codable, CaseIterable, Identifiable {
    case sgd = "SGD"
    case usd = "USD"
    case cny = "CNY"

    var id: Self { self }

    func format(_ amount: Decimal) -> String {
        "\(rawValue) \(amount.formattedAmount)"
    }
}

struct ExchangeRates: Codable, Equatable {
    var sgdPerUSD: Decimal
    var sgdPerCNY: Decimal
    var referenceDay: String? = nil

    func convert(_ amount: Decimal, from source: Currency, to destination: Currency) -> Decimal {
        guard source != destination else { return amount }
        return amount * sgdRate(for: source) / sgdRate(for: destination)
    }

    private func sgdRate(for currency: Currency) -> Decimal {
        switch currency {
        case .sgd: 1
        case .usd: sgdPerUSD
        case .cny: sgdPerCNY
        }
    }
}

enum FlowKind: String, Codable, CaseIterable, Identifiable {
    case deposit, withdrawal

    var id: Self { self }
    var title: String { rawValue.capitalized }
    var icon: String { self == .deposit ? "arrow.down.left" : "arrow.up.right" }
}

struct Money: Codable, Equatable {
    var amount: Decimal
    var currency: Currency

    func value(in currency: Currency, using rates: ExchangeRates) -> Decimal {
        rates.convert(amount, from: self.currency, to: currency)
    }
}

struct CashFlow: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var platform: String
    var kind: FlowKind
    var money: Money
    var rates: ExchangeRates
    var isInternal = false
    var valueAfterFlow: Money?
    var note = ""
    var sheetImportID: String? = nil
    var reportedAmounts: [Money]? = nil

    func value(in currency: Currency) -> Decimal {
        reportedAmounts?.first { $0.currency == currency }?.amount ?? money.value(in: currency, using: rates)
    }

    func signedValue(in currency: Currency) -> Decimal {
        let value = value(in: currency)
        return kind == .deposit ? value : -value
    }
}

struct PlatformValue: Codable, Identifiable, Equatable {
    struct Subtotals: Codable, Equatable {
        var first: Decimal
        var second: Decimal
        var total: Decimal { first + second }
    }

    var id = UUID()
    var platform: String
    var money: Money
    var subtotals: Subtotals? = nil
    var assetAmounts: [AssetAmount]? = nil

    var allocation: [AssetAmount] {
        guard let assetAmounts, !assetAmounts.isEmpty else {
            return [AssetAmount(typeID: AssetType.defaultID, amount: money.amount)]
        }
        return assetAmounts
    }
}

struct Snapshot: Codable, Identifiable, Equatable {
    var id = UUID()
    var date: Date
    var positions: [PlatformValue]
    var rates: ExchangeRates

    func value(in currency: Currency) -> Decimal {
        positions.reduce(0) { $0 + $1.money.value(in: currency, using: rates) }
    }

    func platformValues(in currency: Currency) -> [String: Decimal] {
        positions.reduce(into: [:]) { values, position in
            values[position.platform.platformKey, default: 0] += position.money.value(in: currency, using: rates)
        }
    }

    func assetValues(in currency: Currency) -> [String: Decimal] {
        positions.reduce(into: [:]) { values, position in
            for asset in position.allocation {
                values[asset.typeID, default: 0] += rates.convert(asset.amount, from: position.money.currency, to: currency)
            }
        }
    }
}

struct Portfolio: Codable, Equatable {
    static let startingPlatforms = ["Moomoo", "IBKR", "StashAway", "Endowus", "OKX"]
    static let supportedVersions = 1...2

    var version = 1
    var flows: [CashFlow] = []
    var snapshots: [Snapshot] = []
    var currency: Currency = .sgd
    private(set) var customPlatforms: [String]? = nil
    private(set) var platformIcons: [String: Data]? = nil
    private(set) var customAssetTypes: [AssetType]? = nil
    private(set) var archivedAssetTypes: Set<String>? = nil
    private(set) var assetIcons: [String: Data]? = nil
    private(set) var platformAssetTypes: [String: [String]]? = nil

    private var hasAssetSettings: Bool {
        !(customAssetTypes ?? []).isEmpty || !(archivedAssetTypes ?? []).isEmpty
            || !(assetIcons ?? [:]).isEmpty || !(platformAssetTypes ?? [:]).isEmpty
    }

    var hasRecords: Bool {
        !flows.isEmpty || !snapshots.isEmpty || !(customPlatforms ?? []).isEmpty || !(platformIcons ?? [:]).isEmpty
            || hasAssetSettings
    }

    var platforms: [String] {
        var names: [String: String] = [:]
        let recorded = flows.map(\.platform) + snapshots.flatMap { $0.positions.map(\.platform) }
        for name in Self.startingPlatforms + (customPlatforms ?? []) + recorded {
            if names[name.platformKey] == nil { names[name.platformKey] = name }
        }
        return names.values.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    func platformName(for key: String) -> String? {
        platforms.first { $0.platformKey == key }
    }

    mutating func addPlatform(_ name: String) {
        customPlatforms = (customPlatforms ?? []) + [name]
    }

    func platformIcon(for platform: String) -> Data? {
        platformIcons?[platform.platformKey]
    }

    mutating func setPlatformIcon(_ data: Data?, for platform: String) {
        var icons = platformIcons ?? [:]
        icons[platform.platformKey] = data
        platformIcons = icons.isEmpty ? nil : icons
    }

    var assetTypes: [AssetType] { AssetType.defaults + (customAssetTypes ?? []) }

    func assetType(for id: String) -> AssetType? { assetTypes.first { $0.id == id } }

    func isAssetArchived(_ id: String) -> Bool { archivedAssetTypes?.contains(id) == true }

    func assetIcon(for id: String) -> Data? { assetIcons?[id] }

    func assetDefaults(for platform: String) -> [String] {
        let active = Set(assetTypes.filter { !isAssetArchived($0.id) }.map(\.id))
        var seen: Set<String> = []
        let types = (platformAssetTypes?[platform.platformKey] ?? []).filter {
            active.contains($0) && seen.insert($0).inserted
        }
        return types.isEmpty ? [AssetType.defaultID] : types
    }

    mutating func saveAssetType(_ type: AssetType) {
        var custom = customAssetTypes ?? []
        if let index = custom.firstIndex(where: { $0.id == type.id }) { custom[index] = type }
        else { custom.append(type) }
        customAssetTypes = custom
    }

    mutating func archiveAssetType(_ id: String, archived: Bool) {
        guard id != AssetType.defaultID else { return }
        var types = archivedAssetTypes ?? []
        if archived { types.insert(id) }
        else { types.remove(id) }
        archivedAssetTypes = types.isEmpty ? nil : types
    }

    mutating func setAssetIcon(_ icon: Data?, for id: String) {
        var icons = assetIcons ?? [:]
        icons[id] = icon
        assetIcons = icons.isEmpty ? nil : icons
    }

    mutating func rememberAssetTypes(_ types: [String], for platform: String) {
        var defaults = platformAssetTypes ?? [:]
        defaults[platform.platformKey] = types == [AssetType.defaultID] ? nil : types
        platformAssetTypes = defaults.isEmpty ? nil : defaults
    }

    mutating func upgradeForAssetsIfNeeded() {
        if version == 1 && (hasAssetSettings || snapshots.contains(where: { snapshot in
            snapshot.positions.contains { $0.assetAmounts != nil }
        })) {
            version = Self.supportedVersions.upperBound
        }
    }

    var orderedSnapshots: [Snapshot] {
        snapshots.sorted { $0.date < $1.date }
    }

}

extension String {
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
    var platformKey: String {
        let key = split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US_POSIX"))
        switch key {
        case "stash away": return "stashaway"
        case "ib", "interactive brokers": return "ibkr"
        default: return key
        }
    }
}

extension Date {
    var ledgerMinute: Date {
        Date(timeIntervalSinceReferenceDate: floor(timeIntervalSinceReferenceDate / 60) * 60)
    }
}

struct CashTotals: Equatable {
    var deposits: Decimal = 0
    var withdrawals: Decimal = 0
    var net: Decimal { deposits - withdrawals }

    func gain(at value: Decimal, openingBalance: Decimal = 0) -> Decimal? {
        openingBalance + deposits > 0 ? value - openingBalance - net : nil
    }

    func simpleReturn(at value: Decimal, openingBalance: Decimal = 0) -> Double? {
        gain(at: value, openingBalance: openingBalance).map { ($0 / (openingBalance + deposits)).double }
    }

    init(flows: [CashFlow], currency: Currency, includingInternal: Bool = false) {
        for flow in flows where includingInternal || !flow.isInternal {
            let amount = flow.value(in: currency)
            switch flow.kind {
            case .deposit: deposits += amount
            case .withdrawal: withdrawals += amount
            }
        }
    }
}

struct PlatformGain: Identifiable {
    var id: String { platform.platformKey }
    var platform: String
    var value: Decimal
    var cash: CashTotals
    var gain: Decimal? { cash.gain(at: value) }
    var simpleReturn: Double? { cash.simpleReturn(at: value) }
}

struct AllocationShares {
    let total: Decimal
    let hasNegativeBalances: Bool

    init?(_ balances: [Decimal]) {
        let total = balances.reduce(Decimal.zero, +)
        guard total > 0 else { return nil }
        self.total = total
        hasNegativeBalances = balances.contains { $0 < 0 }
    }

    func share(of balance: Decimal) -> Decimal { balance / total }
}

struct Performance {
    struct TimeWeighted {
        var rate: Double
        var estimated: Bool
    }

    var value: Decimal
    var cash: CashTotals
    var openingBalance: Decimal? = 0
    var gain: Decimal? { openingBalance.flatMap { cash.gain(at: value, openingBalance: $0) } }
    var simple: Double?
    var timeWeighted: TimeWeighted?
    var annualizedMoneyWeighted: Double?
}

struct PerformanceEngine {
    struct Opening {
        var date: Date
        var balance: Decimal?
        var isEstimated: Bool = false
        var isPostFlow: Bool = false
    }

    private struct Event {
        var date: Date
        var amount: Decimal
    }

    private struct Mark {
        var date: Date
        var value: Decimal
    }

    private struct DiscountedTerm {
        var years: Double
        var logAmount: Double
        var sign: Double
    }

    var portfolio: Portfolio
    var currency: Currency

    func platformGains(at snapshot: Snapshot) -> [PlatformGain] {
        let flows = Dictionary(grouping: portfolio.flows.filter { $0.date <= snapshot.date }, by: { $0.platform.platformKey })
        let values = snapshot.platformValues(in: currency)
        var seen: Set<String> = []
        return snapshot.positions.compactMap { position in
            let key = position.platform.platformKey
            guard seen.insert(key).inserted, let value = values[key] else { return nil }
            let cash = CashTotals(flows: flows[key] ?? [], currency: currency, includingInternal: true)
            return PlatformGain(platform: position.platform, value: value, cash: cash)
        }.sorted { $0.platform.localizedStandardCompare($1.platform) == .orderedAscending }
    }

    func opening(at start: Date) -> Opening {
        let flows = portfolio.flows.filter { !$0.isInternal && $0.date <= start }
        let snapshot = portfolio.snapshots.filter { $0.date <= start }.max { $0.date < $1.date }
        var mark = snapshot.map { Mark(date: $0.date, value: $0.value(in: currency)) }
        let laterFlows = flows.filter { flow in mark.map { $0.date < flow.date } ?? true }
        for (date, group) in Dictionary(grouping: laterFlows, by: \.date) {
            if (mark.map { $0.date < date } ?? true), let value = postFlowValue(group) {
                mark = Mark(date: date, value: value)
            }
        }
        guard let mark else {
            return Opening(date: start, balance: flows.contains { $0.date < start } ? nil : 0)
        }
        if mark.date == start {
            return Opening(date: start, balance: mark.value, isPostFlow: true)
        }

        // Carry the last known value to the boundary, adjusting for intervening cash flows.
        let netFlow = laterFlows.filter { $0.date > mark.date && $0.date < start }
            .reduce(Decimal.zero) { $0 + $1.signedValue(in: currency) }
        return Opening(date: start, balance: mark.value + netFlow, isEstimated: true)
    }

    func performance(at snapshot: Snapshot, opening: Opening? = nil, calendar: Calendar = .current) -> Performance {
        let flows = portfolio.flows.filter { flow in
            guard !flow.isInternal, flow.date <= snapshot.date else { return false }
            guard let opening else { return true }
            return opening.isPostFlow ? flow.date > opening.date : flow.date >= opening.date
        }
        let value = snapshot.value(in: currency)
        let totals = CashTotals(flows: flows, currency: currency)
        if let opening, opening.balance == nil {
            return Performance(value: value, cash: totals, openingBalance: nil)
        }
        let balance = opening?.balance ?? 0
        var amounts = Dictionary(grouping: flows, by: \.date).mapValues { flows in
            flows.reduce(Decimal.zero) { $0 + $1.signedValue(in: currency) }
        }
        if let opening, balance != 0 {
            amounts[opening.date, default: 0] += balance
        }
        let events = amounts.map { Event(date: $0.key, amount: $0.value) }.sorted { $0.date < $1.date }

        return Performance(
            value: value,
            cash: totals,
            openingBalance: balance,
            simple: totals.simpleReturn(at: value, openingBalance: balance),
            timeWeighted: timeWeighted(at: snapshot, flows: flows, events: events,
                                       isOpeningEstimated: opening?.isEstimated == true),
            annualizedMoneyWeighted: moneyWeighted(end: Mark(date: snapshot.date, value: value),
                                                   events: events, calendar: calendar)
        )
    }

    private func postFlowValue(_ flows: [CashFlow]) -> Decimal? {
        let marks = flows.compactMap { $0.valueAfterFlow?.value(in: currency, using: $0.rates) }
        guard marks.count == flows.count, let value = marks.first, marks.allSatisfy({ $0 == value }) else { return nil }
        return value
    }

    private func timeWeighted(at snapshot: Snapshot, flows: [CashFlow], events: [Event],
                              isOpeningEstimated: Bool) -> Performance.TimeWeighted? {
        guard let opening = events.first, opening.amount > 0, opening.date < snapshot.date else { return nil }

        // A snapshot and any cash flows in the same minute are treated as a post-flow valuation.
        // An inline valuation must be unambiguous if multiple flows share the minute.
        var values: [Date: Decimal] = [:]
        for (date, group) in Dictionary(grouping: flows, by: \.date) {
            values[date] = postFlowValue(group)
        }
        for stored in portfolio.snapshots where stored.date >= opening.date && stored.date <= snapshot.date {
            values[stored.date] = stored.value(in: currency)
        }
        values[snapshot.date] = snapshot.value(in: currency)
        var start = Mark(date: opening.date, value: values[opening.date] ?? opening.amount)
        let marks = values.filter { $0.key > opening.date }
            .map { Mark(date: $0.key, value: $0.value) }.sorted { $0.date < $1.date }

        var growth = 1.0
        var estimated = isOpeningEstimated
        var eventIndex = 1
        var measuredPeriod = false

        for end in marks {
            var intervening: [Event] = []
            while eventIndex < events.count, events[eventIndex].date <= end.date {
                intervening.append(events[eventIndex])
                eventIndex += 1
            }
            guard start.value >= 0, end.value >= 0 else { return nil }

            // After a fully withdrawn portfolio, the next deposit starts a new invested period.
            if start.value == 0 {
                guard let reopening = intervening.first(where: { $0.amount != 0 }) else {
                    guard end.value == 0 else { return nil }
                    start = end
                    continue
                }
                guard reopening.amount > 0 else { return nil }
                intervening.removeAll { $0.date <= reopening.date }
                start = Mark(date: reopening.date, value: reopening.amount)
                if start.date == end.date {
                    guard start.value == end.value else { return nil }
                    start = end
                    continue
                }
            }

            let duration = end.date.timeIntervalSince(start.date)
            guard duration > 0 else { return nil }
            var netFlow: Decimal = 0
            var weightedFlow = 0.0
            for event in intervening {
                netFlow += event.amount
                let remaining = end.date.timeIntervalSince(event.date)
                if remaining > 0 && event.amount != 0 {
                    estimated = true
                    weightedFlow += event.amount.double * remaining / duration
                }
            }

            // Linked Modified Dietz. A flow at the end mark has zero weight,
            // which reduces to the exact post-flow-adjusted subperiod return.
            let denominator = start.value.double + weightedFlow
            let change = (end.value - start.value - netFlow).double
            guard denominator > 0 else { return nil }
            let factor = 1 + change / denominator
            guard factor.isFinite, factor >= 0 else { return nil }
            growth *= factor
            guard growth.isFinite else { return nil }
            measuredPeriod = true
            start = end
        }

        return measuredPeriod ? .init(rate: growth - 1, estimated: estimated) : nil
    }

    private func moneyWeighted(end: Mark, events: [Event], calendar: Calendar) -> Double? {
        let endDay = calendar.startOfDay(for: end.date)
        var daily = Dictionary(grouping: events, by: { calendar.startOfDay(for: $0.date) })
            .mapValues { $0.reduce(Decimal(0)) { $0 - $1.amount } }
        daily[endDay, default: 0] += end.value
        let dated = daily.filter { $0.value != 0 }.sorted { $0.key < $1.key }
        guard let origin = dated.first?.key, dated.count > 1,
              dated.contains(where: { $0.value > 0 }),
              dated.contains(where: { $0.value < 0 }) else { return nil }
        let terms = dated.map { day, value in
            let years = Double(calendar.dateComponents([.day], from: origin, to: day).day ?? 0) / 365
            return DiscountedTerm(years: years, logAmount: log(abs(value.double)), sign: value > 0 ? 1 : -1)
        }

        let solutions = discountRoots(terms, from: -36, through: 700)
        guard solutions.count == 1 else { return nil }
        return expm1(solutions[0])
    }

    private func discountRoots(_ terms: [DiscountedTerm], from lower: Double, through upper: Double) -> [Double] {
        let signChanges = zip(terms, terms.dropFirst()).filter { $0.0.sign != $0.1.sign }.count
        guard signChanges > 0, let origin = terms.first?.years else { return [] }

        // Factoring out the first exponential preserves the roots and makes its
        // term constant. The derivative then has one fewer term, so its roots
        // delimit monotonic intervals and reveal otherwise ambiguous XIRRs.
        let normalized = terms.map {
            DiscountedTerm(years: $0.years - origin, logAmount: $0.logAmount, sign: $0.sign)
        }
        // Solve in log(1 + rate), scaling each evaluation to avoid overflow.
        func presentValue(_ logGrowth: Double) -> Double {
            let scale = normalized.map { $0.logAmount - logGrowth * $0.years }.max() ?? 0
            return normalized.reduce(0) { sum, term in
                sum + term.sign * exp(term.logAmount - logGrowth * term.years - scale)
            }
        }

        func root(between first: Double, and last: Double, firstValue: Double) -> Double {
            var low = first
            var high = last
            for _ in 0..<64 {
                let mid = (low + high) / 2
                let value = presentValue(mid)
                if value == 0 { return mid }
                if (value > 0) == (firstValue > 0) { low = mid } else { high = mid }
            }
            return (low + high) / 2
        }

        let turningPoints: [Double]
        if signChanges == 1 {
            turningPoints = []
        } else {
            let derivative = normalized.dropFirst().map {
                DiscountedTerm(years: $0.years, logAmount: $0.logAmount + log($0.years), sign: -$0.sign)
            }
            turningPoints = discountRoots(derivative, from: lower, through: upper)
                .filter { $0 > lower && $0 < upper }
        }

        let tolerance = Double(normalized.count) * 2e-15
        var solutions: [Double] = []
        var priorX = lower
        var priorValue = presentValue(lower)
        if abs(priorValue) <= tolerance { solutions.append(lower) }
        for x in turningPoints + [upper] {
            let value = presentValue(x)
            if abs(value) <= tolerance {
                solutions.append(x)
            } else if abs(priorValue) > tolerance && (value > 0) != (priorValue > 0) {
                solutions.append(root(between: priorX, and: x, firstValue: priorValue))
            }
            priorX = x
            priorValue = value
        }
        return solutions
    }
}

extension Decimal {
    var double: Double { NSDecimalNumber(decimal: self).doubleValue }
    var formattedAmount: String { formatted(.number.precision(.fractionLength(2))) }
}
