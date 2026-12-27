import Charts
import SwiftUI

private enum HistoryMetric: String, CaseIterable, Identifiable {
    case value = "Value"
    case simple = "Simple"
    case timeWeighted = "TWR"
    case moneyWeighted = "XIRR"

    var id: Self { self }

    var title: String {
        switch self {
        case .value: "Portfolio value"
        case .simple: "Simple return"
        case .timeWeighted: "Time-weighted return"
        case .moneyWeighted: "Money-weighted return"
        }
    }

    var subtitle: String? {
        switch self {
        case .value, .simple: nil
        case .timeWeighted: "Estimated points use cash-flow timing between valuations."
        case .moneyWeighted: "Annualized XIRR"
        }
    }

    func number(_ result: Performance) -> Double? {
        switch self {
        case .value: result.value.double
        case .simple: result.simple
        case .timeWeighted: result.timeWeighted?.rate
        case .moneyWeighted: result.annualizedMoneyWeighted
        }
    }

    func text(_ result: Performance, currency: Currency) -> String {
        self == .value ? currency.format(result.value) : returnText(number(result))
    }
}

private struct HistoryPoint: Identifiable {
    var snapshot: Snapshot
    var result: Performance
    var platformValues: [String: Decimal]
    var id: UUID { snapshot.id }
    var date: Date { snapshot.date }
}

private struct PlotPoint: Identifiable {
    var point: HistoryPoint
    var number: Double
    var segment: String
    var platform: String?
    var id: String { "\(point.id.uuidString):\(platform ?? "")" }
    var date: Date { point.date }

    static func series(_ points: [HistoryPoint], platform: String? = nil,
                       number: (HistoryPoint) -> Double?) -> [Self] {
        var segment = 0
        return points.compactMap { point in
            guard let number = number(point), number.isFinite else {
                segment += 1
                return nil
            }
            return PlotPoint(point: point, number: number, segment: "\(platform ?? ""):\(segment)", platform: platform)
        }
    }

    static func valueDomain(for plot: [Self]) -> ClosedRange<Double>? {
        let values = plot.map(\.number)
        guard let min = values.min(), let max = values.max() else { return nil }
        let padding = min == max ? Swift.max(abs(min) * 0.03, 0.01) : (max - min) * 0.08
        let lower = min >= 0 ? Swift.max(0, min - padding) : min - padding
        let upper = max <= 0 && min < 0 ? Swift.min(0, max + padding) : max + padding
        return lower...upper
    }
}

private struct ChartPlatform: Identifiable {
    var name: String
    var color: Color
    var id: String { name.platformKey }
}

struct HistoryScreen: View {
    private static let platformColors: [Color] = [
        Theme.accent, .blue, .orange, .purple, .teal, .pink, .indigo, .brown
    ]

    private struct Query: Equatable {
        let portfolio: Portfolio
        let interval: DateInterval?
        let calendar: Calendar
    }

    private struct History {
        let query: Query
        let points: [HistoryPoint]
        let opening: PerformanceEngine.Opening?
    }

    @EnvironmentObject private var store: PortfolioStore
    @Environment(\.timeZone) private var timeZone
    @State private var metric = HistoryMetric.value
    @State private var range = HistoryRange.allTime
    @State private var selection: Date?
    @State private var selectedPlatforms: Set<String> = []
    @State private var gainSnapshotID: UUID?
    @State private var toDelete: Snapshot?
    @State private var history: History?
    @Binding var hidesFinancialValues: Bool
    var add: () -> Void
    var edit: (Snapshot) -> Void

    private var historyCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        return calendar
    }

    var body: some View {
        let portfolio = store.data
        let today = Date.now
        let calendar = historyCalendar
        let ranges = HistoryRange.options(for: portfolio, today: today, calendar: calendar)
        let activeRange = ranges.contains(range) ? range : .allTime
        let query = Query(portfolio: portfolio, interval: activeRange.interval(today: today, calendar: calendar),
                          calendar: calendar)
        let current = history.flatMap { $0.query == query ? $0 : nil }
        CanvasPage {
            PageHeader(title: "History") {
                CurrencyPicker()
                PeekButton(isHidden: $hidesFinancialValues)
                AddButton(title: "Take snapshot", action: add)
            }

            if portfolio.snapshots.isEmpty {
                EmptyPanel(
                    icon: "chart.xyaxis.line",
                    title: "No snapshots yet",
                    detail: "Save your platform balances to start a history of portfolio values and returns."
                )
                Button(action: add) { Label("Take snapshot", systemImage: "camera") }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
            } else {
                performanceChart(current, portfolio: portfolio, ranges: ranges, activeRange: activeRange)
                if let points = current?.points, !points.isEmpty {
                    platformHistory(points, portfolio: portfolio)

                    Text("Snapshots").font(.headline).accessibilityAddTraits(.isHeader)
                    Panel {
                        ForEach(points.reversed()) { point in
                            Button { edit(point.snapshot) } label: {
                                snapshotRow(point, currency: portfolio.currency)
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button("Edit", systemImage: "pencil") { edit(point.snapshot) }
                                Button("Delete", systemImage: "trash", role: .destructive) { toDelete = point.snapshot }
                            }
                            if point.id != points.first?.id {
                                Divider().padding(.horizontal, 16)
                            }
                        }
                    }
                }
            }
        }
        .task(id: query) { await calculateHistory(for: query) }
        .onChange(of: metric) { _, _ in selection = nil }
        .onChange(of: ranges) { _, values in
            if !values.contains(range) { range = .allTime }
        }
        .onChange(of: query.interval) { _, _ in
            selection = nil
            gainSnapshotID = nil
        }
        .confirmationDialog("Delete snapshot?", isPresented: Binding(
            get: { toDelete != nil },
            set: { if !$0 { toDelete = nil } }
        ), titleVisibility: .visible, presenting: toDelete) { snapshot in
            Button("Delete snapshot", role: .destructive) {
                store.delete(snapshot)
                selection = nil
            }
        } message: { _ in
            Text("The snapshot and its chart point will be removed.")
        }
    }

    @ViewBuilder
    private func platformHistory(_ points: [HistoryPoint], portfolio: Portfolio) -> some View {
        let selected = points.first { $0.id == gainSnapshotID }
        if let latest = points.last {
            let point = selected ?? latest
            let gains = PerformanceEngine(portfolio: portfolio, currency: portfolio.currency).platformGains(at: point.snapshot)
            VStack(alignment: .leading, spacing: 10) {
                Text("Platform gain / loss").font(.headline).accessibilityAddTraits(.isHeader)
                Picker("Snapshot", selection: Binding(
                    get: { selected?.id },
                    set: { gainSnapshotID = $0 }
                )) {
                    Text(latest.date.formatted(date: .abbreviated, time: .shortened)).tag(nil as UUID?)
                    ForEach(points.dropLast().reversed()) { item in
                        Text(item.date.formatted(date: .abbreviated, time: .shortened)).tag(Optional(item.id))
                    }
                }
                .pickerStyle(.menu)
                if gains.isEmpty {
                    Text("This snapshot has no recorded platform balances.")
                        .font(.footnote)
                        .foregroundStyle(Theme.muted)
                } else {
                    PlatformGainPanel(gains: gains, currency: portfolio.currency, isHidden: hidesFinancialValues)
                }
            }
        }
    }

    private func calculateHistory(for query: Query) async {
        let job = Task.detached(priority: .userInitiated) {
            let portfolio = query.portfolio
            let engine = PerformanceEngine(portfolio: portfolio, currency: portfolio.currency)
            let opening = query.interval.map { engine.opening(at: $0.start) }
            var points: [HistoryPoint] = []
            for snapshot in portfolio.orderedSnapshots {
                try Task.checkCancellation()
                if let interval = query.interval {
                    if snapshot.date < interval.start { continue }
                    if snapshot.date >= interval.end { break }
                }
                points.append(HistoryPoint(
                    snapshot: snapshot,
                    result: engine.performance(at: snapshot, opening: opening, calendar: query.calendar),
                    platformValues: snapshot.platformValues(in: portfolio.currency)
                ))
            }
            return History(query: query, points: points, opening: opening)
        }
        await withTaskCancellationHandler {
            if let result = try? await job.value, !Task.isCancelled {
                history = result
            }
        } onCancel: {
            job.cancel()
        }
    }

    private func performanceChart(_ history: History?, portfolio: Portfolio, ranges: [HistoryRange],
                                  activeRange: HistoryRange) -> some View {
        let points = history?.points ?? []
        let currency = portfolio.currency
        let choices = metric == .value ? platformChoices(portfolio) : []
        let platforms = choices.filter { selectedPlatforms.contains($0.id) }
        let plot = platforms.isEmpty
            ? PlotPoint.series(points) { metric.number($0.result) }
            : platforms.flatMap { platform in
                PlotPoint.series(points, platform: platform.id) { $0.platformValues[platform.id]?.double }
            }
        let timeline = platforms.isEmpty ? plot.map(\.point) : points
        let cursor = selection.flatMap { date in
            timeline.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        let headline = cursor ?? points.last
        let title = platforms.isEmpty ? metric.title : "Platform value"

        return Panel {
            VStack(alignment: .leading, spacing: 13) {
                Picker("History metric", selection: $metric) {
                    ForEach(HistoryMetric.allCases) { item in
                        Text(item.rawValue).tag(item).accessibilityLabel(item.title)
                    }
                }
                .pickerStyle(.segmented)

                chartControls(choices, selected: platforms.count, ranges: ranges, activeRange: activeRange)

                if history == nil {
                    ProgressView("Calculating returns")
                        .frame(maxWidth: .infinity, minHeight: 132)
                } else if points.isEmpty {
                    chartMessage("No snapshots in this range.")
                } else if hidesFinancialValues && metric == .value {
                    Label("Amounts hidden", systemImage: "eye.slash")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
                } else if metric != .value, let opening = history?.opening, opening.balance == nil {
                    chartMessage("A valuation at or before this range is needed to calculate its return.")
                } else {
                    Text(title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
                    if let headline {
                        if platforms.isEmpty {
                            Text(metric.text(headline.result, currency: currency))
                                .font(.system(.title2, design: .serif, weight: .semibold))
                                .monospacedDigit()
                                .accessibilityLabel(metric.number(headline.result) == nil
                                                    ? "Unavailable" : metric.text(headline.result, currency: currency))
                        }
                        Text(headline.date.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(Theme.muted)
                        if !platforms.isEmpty {
                            platformReadings(platforms, at: headline, currency: currency)
                        }
                    }

                    if let first = timeline.first?.date, let last = timeline.last?.date, !plot.isEmpty {
                        chart(plot, platforms: platforms, cursor: cursor, first: first, last: last, title: title)
                    } else {
                        chartMessage(platforms.isEmpty ? "There is no calculable return in this range yet."
                                                       : "No recorded balances for the selected platforms.")
                    }

                    if metric != .value && history?.opening?.isEstimated == true {
                        Text("Opening balance estimated from the last available valuation.")
                            .font(.caption).foregroundStyle(Theme.muted)
                    }
                    if let subtitle = metric.subtitle,
                       metric != .timeWeighted || points.contains(where: { $0.result.timeWeighted?.estimated == true }) {
                        Text(subtitle).font(.caption).foregroundStyle(Theme.muted)
                    }
                }
            }
            .padding(16)
        }
    }

    private func chartMessage(_ message: String) -> some View {
        Text(message)
            .font(.subheadline)
            .foregroundStyle(Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
    }

    private func chartControls(_ choices: [ChartPlatform], selected: Int, ranges: [HistoryRange],
                               activeRange: HistoryRange) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                if !choices.isEmpty { platformMenu(choices, selected: selected).fixedSize() }
                Spacer(minLength: 0)
                rangeMenu(ranges, activeRange: activeRange).fixedSize()
            }
            VStack(alignment: .leading, spacing: 8) {
                if !choices.isEmpty { platformMenu(choices, selected: selected) }
                rangeMenu(ranges, activeRange: activeRange).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func rangeMenu(_ ranges: [HistoryRange], activeRange: HistoryRange) -> some View {
        Menu {
            ForEach(ranges) { option in
                Button { range = option } label: {
                    if option == activeRange { Label(option.title, systemImage: "checkmark") }
                    else { Text(option.title) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(activeRange.title)
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .font(.footnote.weight(.semibold))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .overlay { Capsule().strokeBorder(Theme.accent.opacity(0.6)) }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel("History time range")
        .accessibilityValue(activeRange.title)
    }

    private func platformChoices(_ portfolio: Portfolio) -> [ChartPlatform] {
        let recorded = Set(portfolio.snapshots.flatMap { $0.positions.map { $0.platform.platformKey } })
        return portfolio.platforms.filter { recorded.contains($0.platformKey) }.enumerated().map { index, name in
            ChartPlatform(name: name, color: Self.platformColors[index % Self.platformColors.count])
        }
    }

    private func platformMenu(_ choices: [ChartPlatform], selected: Int) -> some View {
        Menu {
            Button {
                selectedPlatforms.removeAll()
            } label: {
                if selected == 0 { Label("Portfolio total", systemImage: "checkmark") }
                else { Text("Portfolio total") }
            }
            Divider()
            ForEach(choices) { platform in
                Toggle(platform.name, isOn: Binding(
                    get: { selectedPlatforms.contains(platform.id) },
                    set: { enabled in
                        if enabled { selectedPlatforms.insert(platform.id) }
                        else { selectedPlatforms.remove(platform.id) }
                    }
                ))
                .menuActionDismissBehavior(.disabled)
            }
        } label: {
            Label(selected == 0 ? "Portfolio total" : "Platforms (\(selected))", systemImage: "line.3.horizontal.decrease.circle")
                .font(.subheadline.weight(.semibold))
        }
        .accessibilityLabel("Chart platforms")
        .accessibilityValue(selected == 0 ? "Portfolio total" : "\(selected) selected")
    }

    private func platformReadings(_ platforms: [ChartPlatform], at point: HistoryPoint, currency: Currency) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(platforms) { platform in
                let amount = point.platformValues[platform.id].map(currency.format)
                LabeledContent {
                    Text(amount ?? "—")
                        .monospacedDigit()
                        .accessibilityLabel(amount ?? "No recorded balance")
                } label: {
                    Label {
                        Text(platform.name)
                    } icon: {
                        Circle().fill(platform.color).frame(width: 8, height: 8)
                    }
                }
                .font(.subheadline)
            }
        }
    }

    @ViewBuilder
    private func chart(_ plot: [PlotPoint], platforms: [ChartPlatform], cursor: HistoryPoint?,
                       first: Date, last: Date, title: String) -> some View {
        let groups = Dictionary(grouping: plot, by: \.segment).mapValues(\.count)
        let choices = Dictionary(uniqueKeysWithValues: platforms.map { ($0.id, $0) })
        let padding = max(60, last.timeIntervalSince(first) * 0.05)

        let graph = Chart {
            ForEach(plot) { item in
                let platform = item.platform.flatMap { choices[$0] }
                let color = platform?.color ?? Theme.accent
                if (groups[item.segment] ?? 0) > 1 {
                    LineMark(
                        x: .value("Date", item.date),
                        y: .value(title, item.number),
                        series: .value("Segment", item.segment)
                    )
                    .foregroundStyle(color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                    .accessibilityLabel(Text(platform?.name ?? title))
                } else {
                    PointMark(x: .value("Date", item.date), y: .value(title, item.number))
                        .foregroundStyle(color)
                        .symbolSize(48)
                        .accessibilityLabel(Text(platform?.name ?? title))
                }
            }
            if let cursor {
                RuleMark(x: .value("Selected date", cursor.date)).foregroundStyle(Theme.border)
                ForEach(plot.filter { $0.point.id == cursor.id }) { item in
                    let color = item.platform.flatMap { choices[$0]?.color } ?? Theme.accent
                    PointMark(x: .value("Date", item.date), y: .value(title, item.number))
                        .foregroundStyle(color)
                        .symbolSize(70)
                        .accessibilityHidden(true)
                }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(domain: first.addingTimeInterval(-padding)...last.addingTimeInterval(padding))
        .chartXAxis {
            if first != last {
                AxisMarks(values: .automatic(desiredCount: 3)) { value in
                    AxisValueLabel {
                        if let date = value.as(Date.self) {
                            if last.timeIntervalSince(first) < 86_400 {
                                Text(date.formatted(date: .omitted, time: .shortened))
                            } else {
                                Text(date.formatted(.dateTime.month(.abbreviated).day()))
                            }
                        }
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { value in
                AxisGridLine().foregroundStyle(Theme.border)
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        if metric == .value {
                            Text(number.formatted(.number.notation(.compactName).precision(.fractionLength(0...2))))
                        } else if abs(number) >= 100 {
                            Text((number * 100).formatted(.number.notation(.scientific).precision(.significantDigits(2))) + "%")
                        } else {
                            Text(number.formatted(.percent.precision(.fractionLength(0...1))))
                        }
                    }
                }
            }
        }
        .chartXSelection(value: $selection)
        .frame(height: 184)
        .accessibilityLabel(title + " over time")

        if !platforms.isEmpty, let domain = PlotPoint.valueDomain(for: plot) {
            graph.chartYScale(domain: domain)
        } else {
            graph
        }
    }

    private func snapshotRow(_ point: HistoryPoint, currency: Currency) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(point.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.subheadline.weight(.semibold))
                Text(point.date.formatted(date: .omitted, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                FinancialText(value: metric.number(point.result).map { _ in metric.text(point.result, currency: currency) },
                              label: metric.title, isHidden: hidesFinancialValues && metric == .value)
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(metric == .value ? Color.primary : returnColor(metric.number(point.result)))
                if metric == .timeWeighted && point.result.timeWeighted?.estimated == true {
                    Text("Estimated").font(.caption).foregroundStyle(Theme.muted)
                }
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(Theme.muted)
                .accessibilityHidden(true)
        }
        .padding(16)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
