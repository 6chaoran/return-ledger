import Foundation

enum HistoryRange: Hashable, Identifiable {
    case allTime
    case yearToDate
    case year(Int)

    var id: Self { self }

    var title: String {
        switch self {
        case .allTime: "All time"
        case .yearToDate: "Year to date"
        case .year(let year): String(year)
        }
    }

    static func options(for portfolio: Portfolio, today: Date, calendar: Calendar) -> [Self] {
        let presets: [Self] = [.allTime, .yearToDate]
        let deposits = portfolio.flows.lazy.filter { $0.kind == .deposit && !$0.isInternal }
        guard let first = deposits.map(\.date).min() else { return presets }
        let firstYear = calendar.component(.year, from: first)
        let currentYear = calendar.component(.year, from: today)
        guard firstYear <= currentYear else { return presets }
        return presets + (firstYear...currentYear).reversed().map { .year($0) }
    }

    func interval(today: Date, calendar: Calendar) -> DateInterval? {
        switch self {
        case .allTime:
            return nil
        case .yearToDate:
            guard let year = calendar.dateInterval(of: .year, for: today),
                  let day = calendar.dateInterval(of: .day, for: today) else { return nil }
            return DateInterval(start: year.start, end: day.end)
        case .year(let year):
            guard let date = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) else { return nil }
            return calendar.dateInterval(of: .year, for: date)
        }
    }
}
