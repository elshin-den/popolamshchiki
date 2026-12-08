import Foundation

struct Participant: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
}

struct ParticipantUnits: Codable, Equatable {
    var participantID: UUID
    var count: Int
}

enum SplitMode: String, Codable, CaseIterable {
    case units
    case equal
}

struct LineItem: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var quantity: Int = 1
    var totalMinor: Int
    var splitMode: SplitMode = .units
    var unitShares: [ParticipantUnits] = []
    var equalParticipantIDs: [UUID] = []
    // nil keeps receipts created before the share counter was introduced unchanged.
    var shareCount: Int? = nil

    var allocatedUnits: Int { unitShares.reduce(0) { $0 + $1.count } }
    var totalShares: Int { max(1, shareCount ?? (equalParticipantIDs.isEmpty ? 2 : equalParticipantIDs.count)) }
    var allocatedShares: Int { equalParticipantIDs.count }
    func shares(for participantID: UUID) -> Int {
        equalParticipantIDs.filter { $0 == participantID }.count
    }
    var remainingUnits: Int {
        splitMode == .units ? max(0, quantity - allocatedUnits) : max(0, totalShares - allocatedShares)
    }

    @discardableResult
    mutating func configureShares(_ count: Int) -> Bool {
        guard count >= 1, count >= (splitMode == .equal ? allocatedShares : 0),
              splitMode == .equal || allocatedUnits == 0 else { return false }
        if splitMode == .units {
            unitShares = []
            equalParticipantIDs = []
        }
        splitMode = .equal
        shareCount = count
        return true
    }

    mutating func resetAllocationsAndChangeSplitMode(to mode: SplitMode) {
        guard mode != splitMode else { return }
        unitShares = []
        equalParticipantIDs = []
        splitMode = mode
        shareCount = mode == .equal ? 2 : nil
    }

    @discardableResult
    mutating func changeAllocation(for participantID: UUID, by delta: Int) -> Bool {
        guard delta == 1 || delta == -1 else { return false }
        if splitMode == .equal {
            if delta > 0 {
                guard remainingUnits > 0 else { return false }
                equalParticipantIDs.append(participantID)
            } else {
                guard let index = equalParticipantIDs.lastIndex(of: participantID) else { return false }
                equalParticipantIDs.remove(at: index)
            }
        } else {
            let index = unitShares.firstIndex { $0.participantID == participantID }
            let current = index.map { unitShares[$0].count } ?? 0
            guard (delta > 0 && remainingUnits > 0) || (delta < 0 && current > 0) else { return false }
            if let index {
                let newCount = current + delta
                if newCount == 0 { unitShares.remove(at: index) }
                else { unitShares[index].count = newCount }
            } else {
                unitShares.append(ParticipantUnits(participantID: participantID, count: 1))
            }
        }
        return true
    }
}

struct Adjustment: Identifiable, Codable, Equatable {
    var id = UUID()
    var title: String
    var amountMinor: Int
}

enum ScanConfidence: String, Codable, Equatable {
    case high
    case medium
    case low

    var title: String {
        switch self {
        case .high: "Повышенная уверенность"
        case .medium: "Средняя уверенность — проверьте строки"
        case .low: "Низкая уверенность"
        }
    }
}

struct ScanAssessment: Codable, Equatable {
    var confidence: ScanConfidence
    var reasons: [String]
}

struct CurrencyConversionRate: Codable, Equatable {
    var targetCurrencyCode: String
    // Number of target currency units for one unit of the receipt currency.
    var targetPerReceiptUnit: Decimal
    var source: String? = nil
    var sourceDate: String? = nil

    private enum CodingKeys: String, CodingKey {
        case targetCurrencyCode, targetPerReceiptUnit, source, sourceDate
    }

    init(targetCurrencyCode: String, targetPerReceiptUnit: Decimal,
         source: String? = nil, sourceDate: String? = nil) {
        self.targetCurrencyCode = targetCurrencyCode
        self.targetPerReceiptUnit = targetPerReceiptUnit
        self.source = source
        self.sourceDate = sourceDate
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        targetCurrencyCode = try values.decode(String.self, forKey: .targetCurrencyCode)
        targetPerReceiptUnit = try values.decode(Decimal.self, forKey: .targetPerReceiptUnit)
        source = try values.decodeIfPresent(String.self, forKey: .source)
        sourceDate = try values.decodeIfPresent(String.self, forKey: .sourceDate)
    }

    var sourceLabel: String {
        if source == "NBK" { return "НБК" + (sourceDate.map { " · \($0)" } ?? "") }
        return "Курс указан вручную"
    }
}

struct Bill: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = "Новый чек"
    var createdAt = Date()
    var currencyCode = "RUB"
    var participants: [Participant] = []
    var items: [LineItem] = []
    var adjustments: [Adjustment] = []
    var receiptTotalMinor: Int? = nil
    var payerID: UUID? = nil
    var currencyWasChosenManually = false
    var scanNotes: [String] = []
    var selectedPaymentMethodIDs: [UUID] = []
    var conversionRates: [CurrencyConversionRate] = []
    var distributionLocked = false

    private enum CodingKeys: String, CodingKey {
        case id, title, createdAt, currencyCode, participants, items, adjustments
        case receiptTotalMinor, payerID, currencyWasChosenManually, scanNotes
        case selectedPaymentMethodIDs, conversionRates, distributionLocked
    }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        createdAt = try values.decode(Date.self, forKey: .createdAt)
        currencyCode = try values.decode(String.self, forKey: .currencyCode)
        participants = try values.decode([Participant].self, forKey: .participants)
        items = try values.decode([LineItem].self, forKey: .items)
        adjustments = try values.decode([Adjustment].self, forKey: .adjustments)
        receiptTotalMinor = try values.decodeIfPresent(Int.self, forKey: .receiptTotalMinor)
        payerID = try values.decodeIfPresent(UUID.self, forKey: .payerID)
        // Existing receipts may have had their currency chosen by hand.
        currencyWasChosenManually = try values.decodeIfPresent(Bool.self, forKey: .currencyWasChosenManually) ?? true
        scanNotes = try values.decodeIfPresent([String].self, forKey: .scanNotes) ?? []
        selectedPaymentMethodIDs = try values.decodeIfPresent([UUID].self, forKey: .selectedPaymentMethodIDs) ?? []
        conversionRates = try values.decodeIfPresent([CurrencyConversionRate].self, forKey: .conversionRates) ?? []
        distributionLocked = try values.decodeIfPresent(Bool.self, forKey: .distributionLocked) ?? false
    }

    var calculatedTotalMinor: Int {
        items.reduce(0) { $0 + $1.totalMinor } + adjustments.reduce(0) { $0 + $1.amountMinor }
    }

    mutating func changeCurrencyLabel(to code: String) throws {
        guard let normalized = CurrencyCatalog.normalized(code) else { throw BillCurrencyChangeError.invalidCurrency }
        let old = currencyCode
        guard old != normalized else { return }
        let itemAmounts = items.map { Money.converted($0.totalMinor, from: old, to: normalized, at: 1) }
        let adjustmentAmounts = adjustments.map { Money.converted($0.amountMinor, from: old, to: normalized, at: 1) }
        let convertedTotal = receiptTotalMinor.flatMap { Money.converted($0, from: old, to: normalized, at: 1) }
        guard !itemAmounts.contains(where: { $0 == nil }),
              !adjustmentAmounts.contains(where: { $0 == nil }),
              receiptTotalMinor == nil || convertedTotal != nil else {
            throw BillCurrencyChangeError.amountTooLarge
        }
        for index in items.indices { items[index].totalMinor = itemAmounts[index]! }
        for index in adjustments.indices { adjustments[index].amountMinor = adjustmentAmounts[index]! }
        receiptTotalMinor = convertedTotal
        currencyCode = normalized
        currencyWasChosenManually = true
        conversionRates = []
    }

    mutating func assignRemaining(to participantID: UUID) {
        for index in items.indices {
            if items[index].splitMode == .equal {
                items[index].equalParticipantIDs.append(contentsOf:
                    Array(repeating: participantID, count: items[index].remainingUnits))
                continue
            }
            let remaining = items[index].remainingUnits
            guard remaining > 0 else { continue }
            if let shareIndex = items[index].unitShares.firstIndex(where: { $0.participantID == participantID }) {
                items[index].unitShares[shareIndex].count += remaining
            } else {
                items[index].unitShares.append(ParticipantUnits(participantID: participantID, count: remaining))
            }
        }
    }
}

enum BillCurrencyChangeError: LocalizedError {
    case invalidCurrency, amountTooLarge

    var errorDescription: String? {
        switch self {
        case .invalidCurrency: "Неизвестная валюта чека."
        case .amountTooLarge: "Сумма слишком велика для выбранной валюты."
        }
    }
}

struct AllocationIssue: Identifiable, Equatable {
    let itemID: UUID
    let itemName: String
    let message: String

    var id: UUID { itemID }
}

enum AllocationValidator {
    static func issues(for bill: Bill) -> [AllocationIssue] {
        let participantIDs = Set(bill.participants.map(\.id))
        return bill.items.compactMap { item in
            let assigned = item.splitMode == .equal ? item.allocatedShares : item.allocatedUnits
            let target = item.splitMode == .equal ? item.totalShares : item.quantity
            let hasUnknownParticipant = item.splitMode == .equal
                ? item.equalParticipantIDs.contains { !participantIDs.contains($0) }
                : item.unitShares.contains { !participantIDs.contains($0.participantID) }
            let hasInvalidCount = item.unitShares.contains { $0.count <= 0 }
            let message: String
            if hasUnknownParticipant {
                message = "Есть назначения удалённому участнику. Уберите их."
            } else if hasInvalidCount {
                message = "Есть некорректное количество у участника."
            } else if assigned < target {
                message = "Распределено \(assigned) из \(target). Добавьте ещё \(target - assigned)."
            } else if assigned > target {
                message = "Распределено \(assigned) из \(target). Лишних назначений: \(assigned - target)."
            } else {
                return nil
            }
            return AllocationIssue(itemID: item.id, itemName: item.name, message: message)
        }
    }

    static func saveBlockReason(for bill: Bill) -> String? {
        if bill.items.isEmpty { return "В чеке нет позиций. Добавьте их на основном экране." }
        if bill.participants.isEmpty { return "Нет участников. Добавьте их на основном экране." }
        if let first = issues(for: bill).first {
            return "«\(first.itemName)»: \(first.message) Проверьте подсвеченные позиции."
        }
        return nil
    }
}

enum Money {
    static func fractionDigits(for currency: String) -> Int {
        guard CurrencyCatalog.allCodes.contains(currency.uppercased()) else { return 2 }
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .currency
        formatter.currencyCode = currency.uppercased()
        return min(3, max(0, formatter.maximumFractionDigits))
    }

    static func scale(for currency: String) -> Int {
        (0..<fractionDigits(for: currency)).reduce(1) { value, _ in value * 10 }
    }

    static func display(_ minor: Int, currency: String) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.locale = Locale(identifier: "ru_RU")
        formatter.currencyCode = currency.uppercased()
        let value = NSDecimalNumber(value: minor).dividing(by: NSDecimalNumber(value: scale(for: currency)))
        return formatter.string(from: value) ?? "\(value) \(currency.uppercased())"
    }

    static func editable(_ minor: Int, currency: String = "RUB") -> String {
        let digits = fractionDigits(for: currency)
        let divisor = UInt(scale(for: currency))
        let sign = minor < 0 ? "-" : ""
        let magnitude = minor.magnitude
        if digits == 0 { return "\(sign)\(magnitude)" }
        return "\(sign)\(magnitude / divisor),\(String(format: "%0*d", digits, magnitude % divisor))"
    }

    static func parse(_ text: String, currency: String = "RUB") -> Int? {
        let cleaned = text.replacingOccurrences(of: "−", with: "-")
            .filter { !$0.isWhitespace }
        guard !cleaned.isEmpty,
              cleaned.dropFirst().allSatisfy({ $0.isNumber || $0 == "." || $0 == "," }),
              cleaned.first == "-" || cleaned.first?.isNumber == true else { return nil }
        let negative = cleaned.first == "-"
        let unsigned = negative ? String(cleaned.dropFirst()) : cleaned
        guard unsigned.contains(where: \.isNumber) else { return nil }
        let separator = unsigned.lastIndex(where: { $0 == "." || $0 == "," })
        let fractionalCount = separator.map { unsigned.distance(from: unsigned.index(after: $0), to: unsigned.endIndex) } ?? 0
        let isDecimal = separator != nil && fractionalCount > 0 &&
            fractionalCount <= fractionDigits(for: currency)
        let integerPart = isDecimal ? String(unsigned[..<separator!]) : unsigned
        let groupedInteger = integerPart.range(
            of: #"^\d{1,3}(?:[.,]\d{3})+$"#, options: .regularExpression
        ) != nil
        guard integerPart.isEmpty && isDecimal ||
              (!integerPart.isEmpty && integerPart.allSatisfy(\.isNumber)) ||
              groupedInteger else { return nil }
        let integerDigits = integerPart.filter(\.isNumber)
        let fractionalDigits = isDecimal ? String(unsigned[unsigned.index(after: separator!)...]) : ""
        let normalized = (negative ? "-" : "") + (integerDigits.isEmpty ? "0" : integerDigits) +
            (isDecimal ? "." + fractionalDigits : "")
        guard let value = Decimal(string: normalized, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        let number = NSDecimalNumber(decimal: value).multiplying(by: NSDecimalNumber(value: scale(for: currency)))
        guard number != .notANumber else { return nil }
        let rounded = number.rounding(accordingToBehavior: NSDecimalNumberHandler(
            roundingMode: .plain, scale: 0, raiseOnExactness: false,
            raiseOnOverflow: false, raiseOnUnderflow: false, raiseOnDivideByZero: false
        ))
        guard rounded != .notANumber,
              rounded.compare(NSDecimalNumber(value: Int.min)) != .orderedAscending,
              rounded.compare(NSDecimalNumber(value: Int.max)) != .orderedDescending else { return nil }
        return rounded.intValue
    }

    static func converted(_ minor: Int, from source: String, to target: String,
                          at rate: Decimal) -> Int? {
        let sourceAmount = NSDecimalNumber(value: minor)
            .dividing(by: NSDecimalNumber(value: scale(for: source)))
        let targetAmount = sourceAmount.multiplying(by: NSDecimalNumber(decimal: rate))
            .multiplying(by: NSDecimalNumber(value: scale(for: target)))
        let rounded = targetAmount.rounding(accordingToBehavior: NSDecimalNumberHandler(
            roundingMode: .plain, scale: 0, raiseOnExactness: false,
            raiseOnOverflow: false, raiseOnUnderflow: false, raiseOnDivideByZero: false
        ))
        guard rounded != .notANumber,
              rounded.compare(NSDecimalNumber(value: Int.min)) != .orderedAscending,
              rounded.compare(NSDecimalNumber(value: Int.max)) != .orderedDescending else { return nil }
        return rounded.intValue
    }
}

enum CurrencyCatalog {
    static let allCodes = Set(Locale.commonISOCurrencyCodes)
    static let popularCodes = ["KZT", "RUB", "TRY", "USD", "EUR", "AED", "JPY", "GBP", "CNY"]

    static func normalized(_ code: String?) -> String? {
        guard let code = code?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
              allCodes.contains(code) else { return nil }
        return code
    }

    static func label(for code: String) -> String {
        let name = Locale(identifier: "ru_RU").localizedString(forCurrencyCode: code) ?? code
        return "\(name.capitalized) · \(code)"
    }
}

enum AllocationBucket: Hashable {
    case participant(UUID)
    case unassigned
}

struct BillSummary {
    var amounts: [UUID: Int]
    var unassignedMinor: Int
    var unassignedUnits: Int
    var overallocatedUnits: Int
    var differenceMinor: Int
    var totalMinor: Int
    var hasItems: Bool

    var isReady: Bool {
        hasItems && unassignedUnits == 0 && overallocatedUnits == 0 &&
        unassignedMinor == 0 && differenceMinor == 0 && !amounts.isEmpty
    }
}

enum BillCalculator {
    static func summary(for bill: Bill) -> BillSummary {
        var subtotal: [AllocationBucket: Int] = [:]
        var unassignedUnits = 0
        var overallocatedUnits = 0
        let validIDs = Set(bill.participants.map(\.id))
        let participantOrder = bill.participants.map { AllocationBucket.participant($0.id) }

        for item in bill.items {
            var weights: [AllocationBucket: Int] = [:]
            if item.splitMode == .units {
                for share in item.unitShares where validIDs.contains(share.participantID) && share.count > 0 {
                    weights[.participant(share.participantID), default: 0] += share.count
                }
                let assigned = weights.values.reduce(0, +)
                let remaining = max(0, item.quantity - assigned)
                unassignedUnits += remaining
                overallocatedUnits += max(0, assigned - item.quantity)
                if remaining > 0 { weights[.unassigned] = remaining }
            } else {
                let assignedIDs = item.equalParticipantIDs.filter { validIDs.contains($0) }
                for id in assignedIDs {
                    weights[.participant(id), default: 0] += 1
                }
                let remaining = max(0, item.totalShares - assignedIDs.count)
                unassignedUnits += remaining
                overallocatedUnits += max(0, assignedIDs.count - item.totalShares)
                if remaining > 0 { weights[.unassigned] = remaining }
            }
            let allocated = distribute(item.totalMinor, weights: weights, order: participantOrder + [.unassigned])
            for (bucket, amount) in allocated { subtotal[bucket, default: 0] += amount }
        }

        let adjustmentAmount = bill.adjustments.reduce(0) { $0 + $1.amountMinor }
        if adjustmentAmount != 0 {
            let weights = subtotal.mapValues { max(0, $0) }
            let adjustment = distribute(adjustmentAmount, weights: weights, order: participantOrder + [.unassigned])
            for (bucket, amount) in adjustment { subtotal[bucket, default: 0] += amount }
        }

        let amounts = Dictionary(uniqueKeysWithValues: bill.participants.map {
            ($0.id, subtotal[.participant($0.id), default: 0])
        })
        return BillSummary(
            amounts: amounts,
            unassignedMinor: subtotal[.unassigned, default: 0],
            unassignedUnits: unassignedUnits,
            overallocatedUnits: overallocatedUnits,
            differenceMinor: (bill.receiptTotalMinor ?? bill.calculatedTotalMinor) - bill.calculatedTotalMinor,
            totalMinor: bill.calculatedTotalMinor,
            hasItems: !bill.items.isEmpty
        )
    }

    static func distribute(
        _ amount: Int,
        weights: [AllocationBucket: Int],
        order: [AllocationBucket]
    ) -> [AllocationBucket: Int] {
        let positive = weights.filter { $0.value > 0 }
        let denominator = positive.values.reduce(0, +)
        guard denominator > 0 else { return amount == 0 ? [:] : [.unassigned: amount] }
        let magnitude = abs(amount)
        var result: [AllocationBucket: Int] = [:]
        var remainders: [(AllocationBucket, Int)] = []
        var assigned = 0
        for (bucket, weight) in positive {
            let product = magnitude * weight
            let base = product / denominator
            result[bucket] = base
            assigned += base
            remainders.append((bucket, product % denominator))
        }
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($0.element, $0.offset) })
        remainders.sort {
            if $0.1 != $1.1 { return $0.1 > $1.1 }
            return rank[$0.0, default: Int.max] < rank[$1.0, default: Int.max]
        }
        for (bucket, _) in remainders.prefix(magnitude - assigned) {
            result[bucket, default: 0] += 1
        }
        if amount < 0 { result = result.mapValues { -$0 } }
        return result
    }
}

extension Bill {
    /// Turns a receipt row with several pieces into adjacent, independently assignable items.
    @discardableResult
    mutating func expandSeparateInstances() -> Bool {
        let participantOrder = participants.map(\.id)
        var changed = false
        items = items.flatMap { item -> [LineItem] in
            guard (2...99).contains(item.quantity) else { return [item] }

            if item.splitMode == .equal {
                let base = item.totalMinor / item.quantity
                let remainder = item.totalMinor % item.quantity
                changed = true
                return (0..<item.quantity).map { offset in
                    var instance = item
                    instance.id = offset == 0 ? item.id : UUID()
                    instance.quantity = 1
                    instance.totalMinor = base + (offset < abs(remainder) ? (remainder > 0 ? 1 : -1) : 0)
                    if offset > 0 || item.allocatedShares == 0 {
                        instance.splitMode = .units
                        instance.equalParticipantIDs = []
                        instance.shareCount = nil
                    }
                    return instance
                }
            }

            let validIDs = Set(participantOrder)
            guard item.unitShares.allSatisfy({ validIDs.contains($0.participantID) && $0.count > 0 }),
                  item.allocatedUnits <= item.quantity else { return [item] }
            let owners: [(AllocationBucket, Int)] = participantOrder.compactMap { id in
                let count = item.unitShares.filter { $0.participantID == id }.reduce(0) { $0 + $1.count }
                return count > 0 ? (.participant(id), count) : nil
            } + (item.remainingUnits > 0 ? [(.unassigned, item.remainingUnits)] : [])

            let weights = Dictionary(uniqueKeysWithValues: owners)
            let amounts = BillCalculator.distribute(item.totalMinor, weights: weights,
                                                    order: participantOrder.map { .participant($0) } + [.unassigned])
            var instances: [LineItem] = []
            for (owner, count) in owners {
                let total = amounts[owner, default: 0]
                let base = total / count
                let remainder = total % count
                for offset in 0..<count {
                    var instance = item
                    instance.id = instances.isEmpty ? item.id : UUID()
                    instance.quantity = 1
                    instance.totalMinor = base + (offset < abs(remainder) ? (remainder > 0 ? 1 : -1) : 0)
                    instance.splitMode = .units
                    switch owner {
                    case .participant(let id):
                        instance.unitShares = [ParticipantUnits(participantID: id, count: 1)]
                    case .unassigned:
                        instance.unitShares = []
                    }
                    instance.equalParticipantIDs = []
                    instance.shareCount = nil
                    instances.append(instance)
                }
            }
            changed = true
            return instances
        }
        return changed
    }
}
