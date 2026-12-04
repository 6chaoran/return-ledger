import Foundation

struct RateEstimate {
    var rates: ExchangeRates
    var isOfflineEstimate = false
}

actor ExchangeRateService {
    static let shared = ExchangeRateService()

    private struct Cached: Codable {
        var rates: ExchangeRates
        var checkedAt: Date
    }

    private struct Quote: Decodable {
        var date: String
        var base: String
        var quote: String
        var rate: Decimal
    }

    private enum FetchError: Error {
        case unavailable
        case invalidRates
    }

    private let session: URLSession
    private let cacheFile: URL
    private var cache: [String: Cached]
    private var inFlight: [String: Task<ExchangeRates, Error>] = [:]
    private var failedAt: [String: Date] = [:]

    init(
        session: URLSession = .shared,
        cacheFile: URL = URL.cachesDirectory.appending(path: "ReturnLedger/daily-exchange-rates.json")
    ) {
        self.session = session
        self.cacheFile = cacheFile
        cache = (try? JSONDecoder().decode([String: Cached].self, from: Data(contentsOf: cacheFile))) ?? [:]
    }

    static func day(for date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    func historicalEstimates(for days: Set<String>) async throws -> [String: ExchangeRates] {
        var result: [String: ExchangeRates] = [:]
        for day in days {
            if let entry = cache[day], Self.day(for: entry.checkedAt) > day || entry.rates.referenceDay == day {
                result[day] = entry.rates
            }
        }
        let missing = days.subtracting(result.keys).sorted()
        guard let first = missing.first, let last = missing.last else { return result }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        guard let earliest = formatter.date(from: first) else { throw FetchError.invalidRates }
        let from = formatter.string(from: earliest.addingTimeInterval(-14 * 86_400))
        let quotes: [Quote]
        do {
            quotes = try await Self.downloadQuotes(parameters: [.init(name: "from", value: from), .init(name: "to", value: last)],
                                                  using: session)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            for day in missing {
                if let cached = try? cachedEstimate(for: day) { result[day] = cached.rates }
            }
            return result
        }
        let grouped = Dictionary(grouping: quotes, by: \.date)
        let valid = grouped.keys.sorted().compactMap { day in
            Self.referenceRates(from: grouped[day] ?? [])
        }
        var index = 0
        var previous: ExchangeRates?
        for day in missing {
            while index < valid.count, let reference = valid[index].referenceDay, reference <= day {
                previous = valid[index]
                index += 1
            }
            if let previous, let reference = previous.referenceDay.flatMap(formatter.date(from:)),
               let requested = formatter.date(from: day), requested.timeIntervalSince(reference) <= 14 * 86_400 {
                result[day] = previous
                cache[day] = Cached(rates: previous, checkedAt: .now)
            }
        }
        saveCache()
        return result
    }

    func estimate(for day: String, refresh: Bool = false) async throws -> RateEstimate {
        let now = Date()
        let today = Self.day(for: now)
        if !refresh, let cached = cache[day],
           cached.rates.referenceDay == day
           || (day < today && Self.day(for: cached.checkedAt) > day)
           || now.timeIntervalSince(cached.checkedAt) < 60 * 60 {
            return RateEstimate(rates: cached.rates)
        }
        if !refresh, let failure = failedAt[day], now.timeIntervalSince(failure) < 30 {
            return try cachedEstimate(for: day)
        }

        let request: Task<ExchangeRates, Error>
        if let pending = inFlight[day] {
            request = pending
        } else {
            request = Task { [session] in try await Self.download(day: day, using: session) }
            inFlight[day] = request
        }
        do {
            let rates = try await request.value
            if inFlight.removeValue(forKey: day) != nil {
                failedAt[day] = nil
                cache[day] = Cached(rates: rates, checkedAt: Date())
                saveCache()
            }
            return RateEstimate(rates: rates)
        } catch {
            inFlight[day] = nil
            failedAt[day] = Date()
            return try cachedEstimate(for: day)
        }
    }

    private func saveCache() {
        try? FileManager.default.createDirectory(at: cacheFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(cache).write(to: cacheFile, options: .atomic)
    }

    private func cachedEstimate(for day: String) throws -> RateEstimate {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        guard let requested = formatter.date(from: day),
              let cached = cache.values.filter({ item in
                  guard let reference = item.rates.referenceDay,
                        let rateDate = formatter.date(from: reference) else { return false }
                  let lag = requested.timeIntervalSince(rateDate)
                  return lag >= 0 && lag <= 14 * 86_400
              }).max(by: { ($0.rates.referenceDay ?? "") < ($1.rates.referenceDay ?? "") }) else {
            throw FetchError.unavailable
        }
        return RateEstimate(rates: cached.rates, isOfflineEstimate: true)
    }

    private static func download(day: String, using session: URLSession) async throws -> ExchangeRates {
        let quotes = try await downloadQuotes(parameters: [.init(name: "date", value: day)], using: session)
        guard let rates = referenceRates(from: quotes), let date = rates.referenceDay, date <= day else {
            throw FetchError.invalidRates
        }
        return rates
    }

    private static func downloadQuotes(parameters: [URLQueryItem], using session: URLSession) async throws -> [Quote] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api.frankfurter.dev"
        components.path = "/v2/providers/ecb/rates"
        components.queryItems = [
            .init(name: "base", value: "EUR"),
            .init(name: "quotes", value: "SGD,USD,CNY")
        ] + parameters
        guard let url = components.url else { throw FetchError.unavailable }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (payload, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse, (200...299).contains(response.statusCode) else {
            throw FetchError.unavailable
        }
        return try JSONDecoder().decode([Quote].self, from: payload)
    }

    private static func referenceRates(from quotes: [Quote]) -> ExchangeRates? {
        guard let sgd = quotes.first(where: { $0.quote == "SGD" }),
              let usd = quotes.first(where: { $0.quote == "USD" }),
              let cny = quotes.first(where: { $0.quote == "CNY" }),
              [sgd, usd, cny].allSatisfy({ $0.base == "EUR" && $0.date == sgd.date && $0.rate > 0 }) else { return nil }
        return ExchangeRates(sgdPerUSD: sgd.rate / usd.rate, sgdPerCNY: sgd.rate / cny.rate, referenceDay: sgd.date)
    }
}
