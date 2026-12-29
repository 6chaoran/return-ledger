import Foundation

enum BuiltInAsset: String, CaseIterable {
    case stock, usETFs, sgETFs, gold, crypto

    var name: String {
        switch self {
        case .stock: "Stock"
        case .usETFs: "US ETFs"
        case .sgETFs: "SG ETFs"
        case .gold: "Gold"
        case .crypto: "Crypto"
        }
    }
}

struct AssetType: Codable, Equatable, Identifiable {
    var id: String
    var name: String

    static let defaults = BuiltInAsset.allCases.map { AssetType(id: $0.rawValue, name: $0.name) }
    static let defaultID = BuiltInAsset.stock.rawValue

    var builtIn: BuiltInAsset? { BuiltInAsset(rawValue: id) }

    static func cleanName(_ input: String) -> String {
        input.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

struct AssetAmount: Codable, Equatable, Identifiable {
    var id: String { typeID }
    var typeID: String
    var amount: Decimal

    enum AllocationError: LocalizedError, Equatable {
        case missingAmount, exceedsBalance

        var errorDescription: String? {
            switch self {
            case .missingAmount: "Enter an amount for each editable asset type."
            case .exceedsBalance: "Asset amounts must fit within the platform balance."
            }
        }
    }

    static func split(balance: Decimal, types: [String], entered: [Decimal?]) throws -> [Self] {
        guard let last = types.last, types.count == entered.count + 1,
              Set(types).count == types.count else { throw AllocationError.missingAmount }
        let limits = min(0, balance)...max(0, balance)
        var remaining = balance
        var amounts: [Self] = []
        for (type, input) in zip(types, entered) {
            guard let input else { throw AllocationError.missingAmount }
            guard limits.contains(input) else { throw AllocationError.exceedsBalance }
            remaining -= input
            guard limits.contains(remaining) else { throw AllocationError.exceedsBalance }
            amounts.append(Self(typeID: type, amount: input))
        }
        amounts.append(Self(typeID: last, amount: remaining))
        return amounts
    }
}
