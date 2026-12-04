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
    var id: UUID { snapshot.id }
    var date: Date { snapshot.date }
}

private struct PlotPoint: Identifiable {
    var point: HistoryPoint
    var number: Double
    var segment: Int
    var id: UUID { point.id }
    var date: Date { point.date }
}

struct HistoryScreen: View {
    @EnvironmentObject private var store: PortfolioStore
    @State private var metric = HistoryMetric.value
    @State private var selection: Date?
    @State private var gainSnapshotID: UUID?
    @State private var toDelete: Snapshot?
    @State private var history: (portfolio: Portfolio, points: [HistoryPoint])?
    var add: () -> Void
    var edit: (Snapshot) -> Void

    var body: some View {
        let portfolio = store.data
        CanvasPage {
            PageHeader(title: "History") {
                CurrencyPicker()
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
            } else if let history, history.portfolio == portfolio {
                let points = history.points
                performanceChart(points, currency: portfolio.currency)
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
            } else {
                ProgressView("Calculating returns")
                    .frame(maxWidth: .infinity, minHeight: 132)
            }
        }
        .task(id: portfolio) { await calculateHistory(for: portfolio) }
        .onChange(of: metric) { _, _ in selection = nil }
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
                    PlatformGainPanel(gains: gains, currency: portfolio.currency)
                }
            }
        }
    }

    private func calculateHistory(for portfolio: Portfolio) async {
        let job = Task.detached(priority: .userInitiated) {
            let engine = PerformanceEngine(portfolio: portfolio, currency: portfolio.currency)
            var points: [HistoryPoint] = []
            for snapshot in portfolio.orderedSnapshots {
                try Task.checkCancellation()
                points.append(HistoryPoint(snapshot: snapshot, result: engine.performance(at: snapshot)))
            }
            return points
        }
        await withTaskCancellationHandler {
            if let points = try? await job.value, !Task.isCancelled {
                history = (portfolio, points)
            }
        } onCancel: {
            job.cancel()
        }
    }

    private func performanceChart(_ points: [HistoryPoint], currency: Currency) -> some View {
        let plot = plotPoints(points)
        let selected = selection.flatMap { date in
            plot.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }
        }
        let headline = selected?.point ?? points.last

        return Panel {
            VStack(alignment: .leading, spacing: 13) {
                Picker("History metric", selection: $metric) {
                    ForEach(HistoryMetric.allCases) { item in
                        Text(item.rawValue).tag(item).accessibilityLabel(item.title)
                    }
                }
                .pickerStyle(.segmented)

                Text(metric.title).font(.subheadline.weight(.medium)).foregroundStyle(Theme.muted)
                if let headline {
                    Text(metric.text(headline.result, currency: currency))
                        .font(.system(.title2, design: .serif, weight: .semibold))
                        .monospacedDigit()
                        .accessibilityLabel(metric.number(headline.result) == nil
                                            ? "Unavailable" : metric.text(headline.result, currency: currency))
                    Text(headline.date.formatted(date: .abbreviated, time: .shortened))
                        .font(.caption)
                        .foregroundStyle(Theme.muted)
                }

                if plot.isEmpty {
                    Text("There is no calculable return in this history yet.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
                } else {
                    chart(plot, selected: selected)
                }

                if let subtitle = metric.subtitle,
                   metric != .timeWeighted || points.contains(where: { $0.result.timeWeighted?.estimated == true }) {
                    Text(subtitle).font(.caption).foregroundStyle(Theme.muted)
                }
            }
            .padding(16)
        }
    }

    private func plotPoints(_ points: [HistoryPoint]) -> [PlotPoint] {
        var segment = 0
        return points.compactMap { point in
            guard let number = metric.number(point.result), number.isFinite else {
                segment += 1
                return nil
            }
            return PlotPoint(point: point, number: number, segment: segment)
        }
    }

    private func chart(_ plot: [PlotPoint], selected: PlotPoint?) -> some View {
        let groups = Dictionary(grouping: plot, by: \.segment).mapValues(\.count)
        let first = plot[0].date
        let last = plot[plot.count - 1].date
        let padding = max(60, last.timeIntervalSince(first) * 0.05)

        return Chart {
            ForEach(plot) { item in
                if (groups[item.segment] ?? 0) > 1 {
                    LineMark(
                        x: .value("Date", item.date),
                        y: .value(metric.title, item.number),
                        series: .value("Segment", item.segment)
                    )
                    .foregroundStyle(Theme.accent)
                    .lineStyle(StrokeStyle(lineWidth: 2.5))
                } else {
                    PointMark(x: .value("Date", item.date), y: .value(metric.title, item.number))
                        .foregroundStyle(Theme.accent)
                        .symbolSize(48)
                }
            }
            if let selected {
                RuleMark(x: .value("Selected date", selected.date)).foregroundStyle(Theme.border)
                PointMark(x: .value("Date", selected.date), y: .value(metric.title, selected.number))
                    .foregroundStyle(Theme.accent)
                    .symbolSize(70)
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
                            Text(number.formatted(.number.notation(.compactName).precision(.fractionLength(0...1))))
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
        .accessibilityLabel(metric.title + " over time")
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
                Text(metric.text(point.result, currency: currency))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(metric == .value ? Color.primary : returnColor(metric.number(point.result)))
                    .accessibilityLabel(metric.number(point.result) == nil
                                        ? "Unavailable" : metric.text(point.result, currency: currency))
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
