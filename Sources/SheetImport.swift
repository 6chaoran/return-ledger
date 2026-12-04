import Foundation

struct SheetImport {
    private static let maximumFileSize = 5_000_000

    struct Issue: Identifiable {
        var id: Int { row }
        let row: Int
        let message: String
    }

    struct Row {
        let number: Int
        let date: Date
        let day: String
        let platform: String
        let kind: FlowKind
        let amounts: [Money]
        var importID = ""

        var requiresReference: Bool { amounts.count < Currency.allCases.count }

        func flow(reference: ExchangeRates?) -> CashFlow? {
            var rates = reference
            if let sgd = amount(in: .sgd), let usd = amount(in: .usd), let cny = amount(in: .cny) {
                rates = ExchangeRates(sgdPerUSD: sgd / usd, sgdPerCNY: sgd / cny)
            }
            guard var rates, let primary = amounts.first else { return nil }
            if let sgd = amount(in: .sgd), let usd = amount(in: .usd) { rates.sgdPerUSD = sgd / usd }
            if let cny = amount(in: .cny) {
                let sgd = amount(in: .sgd) ?? primary.value(in: .sgd, using: rates)
                rates.sgdPerCNY = sgd / cny
            }
            return CashFlow(date: date, platform: platform, kind: kind, money: primary, rates: rates,
                            sheetImportID: importID, reportedAmounts: Array(amounts.dropFirst()))
        }

        private func amount(in currency: Currency) -> Decimal? {
            amounts.first { $0.currency == currency }?.amount
        }
    }

    struct Preview {
        var rows: [Row] = []
        var issues: [Issue] = []
        var duplicates = 0
    }

    enum InputError: LocalizedError {
        case noHeader
        case brokenQuote
        case noTransactions
        case fileTooLarge
        case invalidEncoding

        var errorDescription: String? {
            switch self {
            case .noHeader: "Include a header row with Date, Invest To (or Invest or Platform), and at least one currency column."
            case .brokenQuote: "A quoted cell is incomplete. Check the CSV or copy the cells again."
            case .noTransactions: "No transaction rows were found."
            case .fileTooLarge: "Import up to 5 MB at a time."
            case .invalidEncoding: "Export the spreadsheet as a UTF-8 CSV and choose it again."
            }
        }
    }

    private struct Columns {
        let date: Int
        let platform: Int
        let sgd: Int?
        let withdrawals: Int?
        let usd: Int?
        let cny: Int?
        let type: Int?

        init?(_ fields: [String]) {
            let headers = fields.map { $0.trimmed.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            func index(_ alternatives: String...) -> Int? { headers.firstIndex { alternatives.contains($0) } }
            guard let date = index("date", "transaction date"),
                  let platform = index("invest", "platform", "broker", "invest to") else { return nil }
            self.date = date
            self.platform = platform
            sgd = index("sgd in", "sgd", "sgd amount")
            withdrawals = index("sgd out", "sgd withdrawal")
            usd = index("usd", "usd amount")
            cny = index("cny", "cny amount")
            type = index("type", "transaction type", "direction")
            guard [sgd, withdrawals, usd, cny].contains(where: { $0 != nil }) else { return nil }
        }
    }

    static func readFile(_ file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: maximumFileSize + 1) ?? Data()
        guard data.count <= maximumFileSize else { throw InputError.fileTooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw InputError.invalidEncoding }
        return text
    }

    static func parse(_ input: String, excluding imported: Set<String> = [], now: Date = .now) throws -> Preview {
        guard input.utf8.count <= maximumFileSize else { throw InputError.fileTooLarge }
        let text = input.hasPrefix("\u{feff}") ? String(input.dropFirst()) : input
        // A tab inside a quoted CSV header cell is not a column separator.
        let tabHeader = try? cells(in: text, delimiter: "\t", headerOnly: true).first(where: isNonblank)
        let delimiter: Character = tabHeader.flatMap(Columns.init) == nil ? "," : "\t"
        let lines = try cells(in: text, delimiter: delimiter)
        guard let headerIndex = lines.firstIndex(where: isNonblank),
              let columns = Columns(lines[headerIndex]) else { throw InputError.noHeader }
        var result = Preview()
        var occurrences: [String: Int] = [:]
        let dateFormat = DateFormatter()
        dateFormat.locale = Locale(identifier: "en_US_POSIX")
        dateFormat.calendar = Calendar(identifier: .gregorian)
        dateFormat.timeZone = .current

        for index in lines.indices.dropFirst(headerIndex + 1) {
            let values = lines[index]
            guard !values.allSatisfy({ $0.trimmed.isEmpty }) else { continue }
            let number = index + 1
            do {
                var row = try parseRow(values, number: number, columns: columns, formatter: dateFormat, now: now)
                let canonicalAmounts = row.amounts.map { "\($0.currency.rawValue)=\($0.amount.description)" }
                let platformKey = row.platform.platformKey
                let base = [row.day, "\(platformKey.utf8.count):\(platformKey)", row.kind.rawValue] + canonicalAmounts
                let key = base.joined(separator: "|")
                occurrences[key, default: 0] += 1
                row.importID = "\(key)|\(occurrences[key, default: 0])"
                if imported.contains(row.importID) { result.duplicates += 1 } else { result.rows.append(row) }
            } catch let problem as RowError {
                result.issues.append(Issue(row: number, message: problem.message))
            }
        }
        guard !result.rows.isEmpty || !result.issues.isEmpty || result.duplicates > 0 else {
            throw InputError.noTransactions
        }
        return result
    }

    private struct RowError: Error {
        var message: String
        init(_ message: String) { self.message = message }
    }

    private static func parseRow(
        _ values: [String], number: Int, columns: Columns, formatter: DateFormatter, now: Date
    ) throws -> Row {
        func value(_ index: Int?) -> String {
            guard let index, values.indices.contains(index) else { return "" }
            return values[index].trimmed
        }

        let rawDate = value(columns.date)
        let format = rawDate.contains("/") ? "d/M/yyyy" : "yyyy-MM-dd"
        formatter.dateFormat = format
        guard let date = formatter.date(from: rawDate), date <= now,
              (rawDate.contains("/") ? rawDate.split(separator: "/").count == 3 : formatter.string(from: date) == rawDate) else {
            throw RowError("Use a past or current date in YYYY-MM-DD or DD/MM/YYYY format.")
        }
        let platform = value(columns.platform)
        guard !platform.isEmpty, platform.count <= 80 else { throw RowError("Enter a platform.") }

        let direction = value(columns.type).lowercased()
        let explicit: FlowKind?
        switch direction {
        case "deposit", "in": explicit = .deposit
        case "withdraw", "withdrawal", "out": explicit = .withdrawal
        case "": explicit = nil
        default: throw RowError("Use Deposit or Withdrawal in the Type column.")
        }

        func readAmount(_ index: Int?) throws -> Decimal {
            let raw = value(index)
            guard !raw.isEmpty else { return 0 }
            guard let amount = numberValue(raw), abs(amount) <= Decimal(1_000_000_000_000) else {
                throw RowError("Check the currency amounts or use a blank cell.")
            }
            return amount
        }

        let sgd = try readAmount(columns.sgd)
        let withdrawn = try readAmount(columns.withdrawals)
        let usd = try readAmount(columns.usd)
        let cny = try readAmount(columns.cny)
        guard sgd == 0 || withdrawn == 0 else { throw RowError("Use one of SGD in or SGD out for each row.") }
        let kind: FlowKind = explicit ?? (withdrawn != 0 || sgd < 0 || (sgd == 0 && (usd < 0 || cny < 0)) ? .withdrawal : .deposit)
        guard kind != .deposit || (withdrawn == 0 && [sgd, usd, cny].allSatisfy({ $0 >= 0 })) else {
            throw RowError("The signs or columns conflict with the transaction type.")
        }

        let amounts = [(Currency.sgd, withdrawn == 0 ? sgd : withdrawn), (.usd, usd), (.cny, cny)].compactMap {
            $0.1 == 0 ? nil : Money(amount: abs($0.1), currency: $0.0)
        }
        guard !amounts.isEmpty else { throw RowError("Enter a nonzero amount.") }
        return Row(number: number, date: date, day: ExchangeRateService.day(for: date),
                   platform: platform, kind: kind, amounts: amounts)
    }

    private static func numberValue(_ value: String) -> Decimal? {
        var text = value.trimmed
        for prefix in ["SGD", "USD", "CNY", "S$", "US$", "$", "¥"] where text.hasPrefix(prefix) {
            text = String(text.dropFirst(prefix.count)).trimmed
            break
        }
        if text.hasPrefix("(") && text.hasSuffix(")") { text = "-" + text.dropFirst().dropLast() }
        let format = #"^[+−-]?(?:[0-9]+|[0-9]{1,3}(?:,[0-9]{3})+)(?:\.[0-9]+)?$"#
        guard text.count <= 28, text.range(of: format, options: .regularExpression) != nil else { return nil }
        return Decimal(string: text.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "−", with: "-"),
                       locale: Locale(identifier: "en_US_POSIX"))
    }

    private static func isNonblank(_ row: [String]) -> Bool {
        row.contains { !$0.trimmed.isEmpty }
    }

    private static func cells(in text: String, delimiter: Character, headerOnly: Bool = false) throws -> [[String]] {
        var lines: [[String]] = []
        var row: [String] = []
        var cell = ""
        var quoted = false
        var characters = text.makeIterator()
        var current = characters.next()
        while let character = current {
            let next = characters.next()
            current = next
            if character == "\"" && (quoted || cell.isEmpty) {
                if quoted && next == "\"" {
                    cell.append(character)
                    current = characters.next()
                } else {
                    quoted.toggle()
                }
            } else if !quoted && (character == delimiter || character.isNewline) {
                row.append(cell)
                cell = ""
                if character.isNewline {
                    lines.append(row)
                    if headerOnly && isNonblank(row) { return lines }
                    row = []
                }
            } else {
                cell.append(character)
            }
        }
        guard !quoted else { throw InputError.brokenQuote }
        if !cell.isEmpty || !row.isEmpty { lines.append(row + [cell]) }
        return lines
    }
}
