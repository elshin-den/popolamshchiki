import Foundation
import Vision
import ImageIO

enum RecognitionEngine: String, CaseIterable {
    case appleVision
    case openAISol

    static let defaultValue: RecognitionEngine = .openAISol
    static let available: [RecognitionEngine] = [.openAISol, .appleVision]

    var title: String {
        switch self {
        case .appleVision: "Apple Vision"
        case .openAISol: "GPT‑6.1 Sol"
        }
    }
}

enum OCRLanguage: String, CaseIterable {
    case automatic
    case russian
    case turkish
    case english

    var title: String {
        switch self {
        case .automatic: "Авто"
        case .russian: "Русский"
        case .turkish: "Türkçe"
        case .english: "English"
        }
    }

    var requestedCodes: [String] {
        switch self {
        case .automatic: ["ru-RU", "kk-KZ", "tr-TR", "en-US"]
        case .russian: ["ru-RU", "en-US"]
        case .turkish: ["tr-TR", "en-US"]
        case .english: ["en-US"]
        }
    }
}

struct ScannedReceipt {
    let items: [LineItem]
    let adjustments: [Adjustment]
    let totalMinor: Int?
    let currencyCode: String?
    let recognizedLines: [String]
    var assessment: ScanAssessment? = nil
}

struct PositionedReceiptText {
    let text: String
    let y: Double
    let x: Double
    let width: Double
    let confidence: Float
}

enum ReceiptScanner {
    static func scan(imageData: Data, language: OCRLanguage = .automatic) throws -> ScannedReceipt {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw NSError(domain: "DolyaOCR", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Не удалось открыть изображение чека."])
        }
        let orientations: [CGImagePropertyOrientation] = [.up, .right, .left, .down]
        var best: ScannedReceipt?
        var bestScore = Int.min
        for orientation in orientations {
            let result = try recognize(cgImage: cgImage, orientation: orientation, language: language)
            let score = qualityScore(result)
            if score > bestScore { best = result; bestScore = score }
        }
        return best ?? ScannedReceipt(items: [], adjustments: [], totalMinor: nil,
                                      currencyCode: nil, recognizedLines: [])
    }

    private static func recognize(cgImage: CGImage, orientation: CGImagePropertyOrientation,
                                  language: OCRLanguage) throws -> ScannedReceipt {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = Set(try request.supportedRecognitionLanguages())
        let selected = language.requestedCodes.filter { supported.contains($0) }
        guard !selected.isEmpty else {
            throw NSError(domain: "DolyaOCR", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Выбранный язык не поддерживается на этом устройстве."])
        }
        request.recognitionLanguages = selected
        request.automaticallyDetectsLanguage = language == .automatic
        try VNImageRequestHandler(cgImage: cgImage, orientation: orientation).perform([request])
        let observations = request.results ?? []
        let rows = observations.compactMap { observation -> PositionedReceiptText? in
            guard let candidate = observation.topCandidates(1).first else { return nil }
            let text = candidate.string
            return PositionedReceiptText(text: text, y: Double(observation.boundingBox.midY),
                                         x: Double(observation.boundingBox.minX),
                                         width: Double(observation.boundingBox.width),
                                         confidence: candidate.confidence)
        }.sorted { a, b in
            if abs(a.y - b.y) > 0.018 { return a.y > b.y }
            return a.x < b.x
        }
        var lines: [(y: Double, parts: [(x: Double, text: String)])] = []
        for row in rows {
            if let index = lines.indices.last, abs(lines[index].y - row.y) < 0.018 {
                lines[index].parts.append((row.x, row.text))
            } else {
                lines.append((row.y, [(row.x, row.text)]))
            }
        }
        let textLines = lines.map { line in
            line.parts.sorted { $0.x < $1.x }.map(\.text).joined(separator: " ")
        }
        let plain = ReceiptTextParser.parse(textLines)
        if let table = ReceiptLayoutParser.parse(rows, fallback: plain,
            recoverQuantity: { y, centerX in
                let quantityRequest = VNRecognizeTextRequest()
                quantityRequest.recognitionLevel = .fast
                quantityRequest.usesLanguageCorrection = false
                quantityRequest.recognitionLanguages = ["en-US"]
                quantityRequest.minimumTextHeight = 0.005
                quantityRequest.regionOfInterest = CGRect(
                    x: max(0, centerX - 0.0275), y: max(0, y - 0.0175),
                    width: 0.055, height: 0.035)
                guard (try? VNImageRequestHandler(cgImage: cgImage, orientation: orientation)
                    .perform([quantityRequest])) != nil else { return nil }
                return quantityRequest.results?.compactMap { $0.topCandidates(1).first?.string }.first
            }),
           qualityScore(table) > qualityScore(plain) {
            var result = table
            result.assessment = assess(result, rows: rows)
            return result
        }
        var result = plain
        result.assessment = assess(result, rows: rows)
        return result
    }

    private static func assess(_ result: ScannedReceipt,
                               rows: [PositionedReceiptText]) -> ScanAssessment {
        let calculated = result.items.reduce(0) { $0 + $1.totalMinor } +
            result.adjustments.reduce(0) { $0 + $1.amountMinor }
        var reasons: [String] = []
        var confidence: ScanConfidence = .high
        if result.items.isEmpty {
            reasons.append("Позиции с ценами не найдены.")
            confidence = .low
        }
        if let total = result.totalMinor {
            if calculated != total {
                reasons.append("Сумма позиций расходится с итогом чека.")
                let difference = abs(calculated - total)
                confidence = difference <= max(100, abs(total) / 10) ? .medium : .low
            }
        } else {
            reasons.append("Итог чека не найден, поэтому суммы нельзя сверить.")
            confidence = result.items.count >= 3 ? .medium : .low
        }

        let lines = result.recognizedLines
        let header = lines.firstIndex {
            $0.range(of: #"(?i)(блюд|наименование|наименован|кол-во|quantity|item|urun|ürün)"#,
                      options: .regularExpression) != nil
        }
        let body = lines.dropFirst(header.map { $0 + 1 } ?? 0).prefix {
            $0.range(of: #"(?i)(итог(?:о)?|всего|к оплате|total|toplam|odenecek)"#,
                     options: .regularExpression) == nil
        }
        let hasQuantityColumn = lines.prefix((header ?? -1) + 1).contains {
            $0.range(of: #"(?i)(кол-во|quantity|adet|miktar)"#,
                     options: .regularExpression) != nil
        }
        if hasQuantityColumn && body.contains(where: { line in
            line.rangeOfCharacter(from: .letters) != nil &&
            line.range(of: #"\b\d{1,2}[.,]0{1,2}\s*$"#,
                          options: .regularExpression) != nil &&
            line.range(of: #"\d+[.,]\d{2}.*\d+[.,]\d{2}"#,
                          options: .regularExpression) == nil
        }) {
            reasons.append("Есть строка с количеством, но без цены: блюдо могло пропасть.")
        }
        if result.items.contains(where: {
            $0.name.range(of: #"^\d+\s*(мл|ml|л|l)\b"#,
                             options: [.regularExpression, .caseInsensitive]) != nil
        }) {
            reasons.append("Есть позиция с неполным названием.")
        }
        if result.items.contains(where: { $0.name.first?.isLowercase == true }) ||
           result.items.filter({
               $0.name.range(of: #"\b(блюдо|порция)\b"#,
                              options: [.regularExpression, .caseInsensitive]) != nil
           }).count >= 2 {
            reasons.append("Некоторые названия выглядят обрезанными или содержат текст из соседней колонки.")
        }
        if result.items.contains(where: {
            $0.name.range(of: #"(?i)\b(с|из|в|на|with|of)\s*$"#,
                             options: .regularExpression) != nil
        }) {
            reasons.append("Одно из названий обрывается посреди фразы.")
        }
        let genericNames = result.items.filter {
            $0.name.range(of: #"(?i)^(?:\[|\d+\s+\d+[.,]\d+\s*[xх×]|(?:полный расчет\s+)?товар\b)"#,
                             options: .regularExpression) != nil
        }.count
        if genericNames >= 2 && genericNames * 2 >= result.items.count {
            reasons.append("Названия большинства блюд не распознаны: видны только числа или служебные слова.")
            confidence = .low
        } else if genericNames > 0 {
            reasons.append("Некоторые названия блюд не распознаны.")
        }
        let numericRows = rows.filter { $0.text.rangeOfCharacter(from: .decimalDigits) != nil }
        if numericRows.count >= 5 &&
           numericRows.filter({ $0.confidence < 0.45 }).count * 4 >= numericRows.count {
            reasons.append("Часть цифр распознана неуверенно.")
        }
        if confidence == .high && !reasons.isEmpty { confidence = .medium }
        if reasons.isEmpty {
            reasons.append("Итог сходится, явных пропусков не обнаружено.")
        }
        return ScanAssessment(confidence: confidence, reasons: reasons)
    }

    private static func qualityScore(_ result: ScannedReceipt) -> Int {
        let calculated = result.items.reduce(0) { $0 + $1.totalMinor } +
            result.adjustments.reduce(0) { $0 + $1.amountMinor }
        var score = result.items.count * 5
        if let total = result.totalMinor {
            score += 40
            if calculated == total { score += 30 }
            else if abs(calculated - total) <= max(100, total / 20) { score += 8 }
        }
        return score
    }
}

enum ReceiptTextParser {
    static func parse(_ lines: [String]) -> ScannedReceipt {
        var items: [LineItem] = []
        var alternativePrices: [(index: Int, amount: Int)] = []
        var adjustments: [Adjustment] = []
        var total: Int?
        var totalPriority = 0
        var pendingName: String?
        var waitingForTotalPriority = 0
        var inSummary = false
        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"(\d)[.,]\s+(\d{2})\b"#, with: "$1,$2",
                                      options: .regularExpression)
            let lower = line.folding(options: [.diacriticInsensitive, .caseInsensitive],
                                     locale: Locale(identifier: "en_US_POSIX")).lowercased()
            guard !line.isEmpty else { continue }
            if waitingForTotalPriority > 0 {
                if let match = trailingPrice(in: line),
                   line[..<match.range.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: "* \t")).isEmpty {
                    if waitingForTotalPriority >= totalPriority {
                        total = match.price
                        totalPriority = waitingForTotalPriority
                    }
                    waitingForTotalPriority = 0
                    continue
                }
                waitingForTotalPriority = 0
            }
            if lower.range(of: #"(скидка|discount|indirim)"#, options: .regularExpression) != nil {
                if let price = trailingPrice(in: line)?.price {
                    adjustments.append(Adjustment(title: "Скидка", amountMinor: -abs(price)))
                }
                pendingName = nil
                continue
            }
            if lower.range(of: #"(сервис|обслуживание|чаевые|service|tip|servis|bahsis)"#, options: .regularExpression) != nil {
                if let price = trailingPrice(in: line)?.price {
                    adjustments.append(Adjustment(title: "Сервис", amountMinor: abs(price)))
                }
                pendingName = nil
                continue
            }
            if lower.range(of: #"(итог(?:о)?|всего|к оплате|total|grand total|toplam|odenecek|\btop\b)"#, options: .regularExpression) != nil {
                let guestSubtotal = lower.range(of: #"гость\s*\d|guest\s*\d"#, options: .regularExpression) != nil
                let priority = lower.contains("к оплате") || lower.contains("odenecek") || lower.contains("grand total") ? 3 :
                    lower.contains("всего") ? 1 : 2
                let normalizedTotal = line.replacingOccurrences(
                    of: #"(?i)(к оплате:\s*)[Зз](?=\s+\d{3}[.,]\d{2})"#,
                    with: "$1 3", options: .regularExpression)
                if let value = firstPrice(in: normalizedTotal) {
                    if !guestSubtotal && priority >= totalPriority {
                        total = value
                        totalPriority = priority
                    }
                } else if !guestSubtotal {
                    waitingForTotalPriority = priority
                }
                if !guestSubtotal { inSummary = true }
                pendingName = nil
                continue
            }
            if lower.range(of: #"(кассир|инн|наличн|безнал|сдача|карта|терминал|дата|время|чек №|ндс|tax|receipt|оплата|^рубли\b|^rubles\b|tarih|saat|fis no|kdv|kredi|nakit|pos no|eku no|isyeri|islem no|ref no|onay|vakifbank|satis|kart|banka|bank|garanti|bu islem|gerceklestir|tutari|meris|mersis)"#, options: .regularExpression) != nil {
                pendingName = nil
                continue
            }
            if inSummary { continue }
            guard let match = trailingPrice(in: line), match.price > 0 else {
                if line.rangeOfCharacter(from: .letters) != nil { pendingName = line }
                continue
            }
            var name = String(line[..<match.range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if match.price <= 100 &&
               String(line[match.range]).range(of: #"^\d{1,2}[.,]0{1,3}$"#, options: .regularExpression) != nil &&
               name.rangeOfCharacter(from: .letters) != nil {
                pendingName = name
                continue
            }
            if name.rangeOfCharacter(from: .letters) == nil, let pendingName {
                name = pendingName + " " + name
            }
            pendingName = nil
            if let taxRange = name.range(of: #"\s*%\s*\d{1,2}\s*\*?\s*$"#, options: .regularExpression) {
                name = String(name[..<taxRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            name = name.trimmingCharacters(in: CharacterSet(charactersIn: "* "))
            guard name.rangeOfCharacter(from: .letters) != nil else { continue }
            var quantity = 1
            if let range = name.range(of: #"\b\d+\s*[xх×]\s*\d+(?:[.,]\d{1,2})?\s*$"#, options: .regularExpression) {
                let fragment = String(name[range])
                if let countText = fragment.components(separatedBy: CharacterSet(charactersIn: "xх×")).first,
                   let count = Int(countText.trimmingCharacters(in: .whitespaces)), count > 0, count < 1000 {
                    quantity = count
                    name = String(name[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else if let range = name.range(of: #"\b\d+\s*[xх×]\s*$"#, options: .regularExpression) {
                let digits = name[range].filter(\.isNumber)
                if let count = Int(digits), count > 0, count < 1000 {
                    quantity = count
                    name = String(name[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            } else if let range = name.range(of: #"\b\d{1,3}\s+\d+(?:[.,]\d{2})\s*$"#, options: .regularExpression) {
                let fragments = name[range].split(whereSeparator: \.isWhitespace)
                if fragments.count == 2,
                   let count = Int(fragments[0]), count > 0,
                   let unit = Money.parse(String(fragments[1])),
                   abs(count * unit - match.price) <= count {
                    quantity = count
                    name = String(name[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            if let range = name.range(of: #"\b\d{1,2}[.,]0{1,3}\s*$"#, options: .regularExpression),
               let count = Int(name[range].split(separator: ".").first?.split(separator: ",").first ?? ""),
               (1...99).contains(count) {
                quantity = count
                name = String(name[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard !name.isEmpty else { continue }
            items.append(LineItem(name: name, quantity: quantity, totalMinor: match.price))
            if let alternative = match.alternative {
                alternativePrices.append((items.count - 1, alternative))
            }
        }
        if let total, !alternativePrices.isEmpty && alternativePrices.count <= 14 {
            let target = total - adjustments.reduce(0) { $0 + $1.amountMinor }
            let initial = items.reduce(0) { $0 + $1.totalMinor }
            var bestMask = 0
            var bestDifference = abs(initial - target)
            for mask in 1..<(1 << alternativePrices.count) {
                var sum = initial
                for (bit, alternative) in alternativePrices.enumerated() where mask & (1 << bit) != 0 {
                    sum += alternative.amount - items[alternative.index].totalMinor
                }
                let difference = abs(sum - target)
                if difference < bestDifference {
                    bestDifference = difference
                    bestMask = mask
                }
            }
            for (bit, alternative) in alternativePrices.enumerated() where bestMask & (1 << bit) != 0 {
                items[alternative.index].totalMinor = alternative.amount
            }
        }
        let upperText = lines.joined(separator: " ").uppercased()
        let currency: String?
        if upperText.contains("₸") || upperText.range(of: #"\b(?:KZT|ТГ|ТЕНГЕ)\b"#, options: .regularExpression) != nil {
            currency = "KZT"
        } else if upperText.contains("₺") || upperText.range(of: #"\bTL\b"#, options: .regularExpression) != nil ||
            upperText.contains("TOPLAM") || upperText.contains("TOPKDV") {
            currency = "TRY"
        } else if upperText.contains("₽") { currency = "RUB" }
        else if upperText.contains("€") { currency = "EUR" }
        else if upperText.contains("$") { currency = "USD" }
        else { currency = nil }
        return ScannedReceipt(items: items, adjustments: adjustments,
                              totalMinor: total, currencyCode: currency, recognizedLines: lines)
    }

    private static let pricePattern = #"(?:\d{1,3}(?:[ .\u00A0]\d{3})+|\d+)[.,]\d{2}"#

    private static func firstPrice(in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: pricePattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range, in: text) else { return nil }
        return Money.parse(String(text[range]))
    }

    private static func trailingPrice(in text: String) -> (range: Range<String.Index>, price: Int, alternative: Int?)? {
        guard let regex = try? NSRegularExpression(pattern: pricePattern),
              let match = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let range = Range(match.range, in: text) else { return nil }
        let trailing = text[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard ["", "₽", "р", "руб", "₺", "tl", "$", "€", "₸", "тг", "kzt"].contains(trailing.lowercased()) else { return nil }
        let value = String(text[range])
        guard let minor = Money.parse(value) else { return nil }
        let suffix = value.range(of: #"[ .\u00A0](\d{1,3}[.,]\d{2})$"#, options: .regularExpression)
            .flatMap { value[$0].dropFirst().description }
        let alternative = suffix.flatMap { Money.parse($0) }.flatMap { $0 == minor ? nil : $0 }
        return (range, minor, alternative)
    }
}

enum ReceiptLayoutParser {
    private struct Row {
        var y: Double
        var name: String
        var quantity: Int
        var totalMinor: Int
    }

    static func parse(_ observations: [PositionedReceiptText], fallback: ScannedReceipt,
                      recoverQuantity: (Double, Double) -> String?) -> ScannedReceipt? {
        guard let nameHeader = observations.first(where: { folded($0.text).contains("наименование") }),
              let priceHeader = observations.first(where: {
                  abs($0.y - nameHeader.y) < 0.025 && folded($0.text).contains("сумма")
              }),
              let quantityHeader = observations.first(where: {
                  abs($0.y - nameHeader.y) < 0.025 && folded($0.text).contains("кол-во")
              }),
              let totalLabel = observations.first(where: {
                  folded($0.text).contains("итого к оплате") && $0.y < nameHeader.y
              }) else { return nil }

        let nameLimit = quantityHeader.x - 0.01
        let priceLimit = priceHeader.x - 0.025
        let table = observations.enumerated().filter {
            $0.element.y < nameHeader.y - 0.015 &&
            $0.element.y > totalLabel.y + 0.02
        }
        let names = table.filter { $0.element.x < nameLimit &&
            $0.element.text.rangeOfCharacter(from: .letters) != nil }
        let prices = table.compactMap { entry -> (PositionedReceiptText, Int)? in
            guard entry.element.x >= priceLimit,
                  let amount = isolatedPrice(entry.element.text), amount > 0 else { return nil }
            return (entry.element, amount)
        }
        guard prices.count >= 2 else { return nil }

        var rows: [Row] = []
        var usedNameIndices: Set<Int> = []
        for (price, amount) in prices {
            guard let match = names.filter({ !usedNameIndices.contains($0.offset) &&
                abs($0.element.y - price.y) < 0.014
            }).min(by: { abs($0.element.y - price.y) < abs($1.element.y - price.y) }) else { continue }
            usedNameIndices.insert(match.offset)
            let quantityText = table.map(\.element).filter {
                $0.x >= nameLimit && $0.x < priceLimit && abs($0.y - price.y) < 0.014
            }.min(by: { abs($0.y - price.y) < abs($1.y - price.y) })?.text
            let recovered = quantityText == nil ? recoverQuantity(price.y,
                quantityHeader.x + quantityHeader.width) : nil
            let quantity = (quantityText ?? recovered).flatMap {
                Int($0.trimmingCharacters(in: .whitespaces))
            }
            rows.append(Row(y: match.element.y, name: match.element.text,
                            quantity: quantity.flatMap { (1...99).contains($0) ? $0 : nil } ?? 1,
                            totalMinor: amount))
            if let quantityText, quantity == nil {
                rows[rows.count - 1].name += " (\(quantityText))"
            }
        }
        rows.sort { $0.y > $1.y }
        guard rows.count >= 2 else { return nil }

        for continuation in names.filter({ !usedNameIndices.contains($0.offset) })
            .sorted(by: { $0.element.y > $1.element.y }) {
            guard let rowIndex = rows.lastIndex(where: { $0.y > continuation.element.y }) else { continue }
            let fragment = continuation.element.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !fragment.isEmpty else { continue }
            if fragment.first?.isLowercase == true,
               rows[rowIndex].name.last?.isLetter == true {
                rows[rowIndex].name += fragment
            } else {
                rows[rowIndex].name += " " + fragment
            }
        }

        return ScannedReceipt(
            items: rows.map { LineItem(name: $0.name, quantity: $0.quantity,
                                       totalMinor: $0.totalMinor) },
            adjustments: fallback.adjustments,
            totalMinor: fallback.totalMinor,
            currencyCode: fallback.currencyCode,
            recognizedLines: fallback.recognizedLines
        )
    }

    private static func folded(_ value: String) -> String {
        value.folding(options: [.diacriticInsensitive, .caseInsensitive],
                      locale: Locale(identifier: "ru_RU")).lowercased()
    }

    private static func isolatedPrice(_ value: String) -> Int? {
        let clean = value.trimmingCharacters(in: CharacterSet(charactersIn: "*₽₺€$ \t"))
            .replacingOccurrences(of: #"(\d)[.,]\s+(\d{2})\b"#, with: "$1,$2",
                                  options: .regularExpression)
        guard clean.range(of: #"^(?:\d{1,3}(?:[ .\u00A0]\d{3})+|\d+)[.,]\d{2}$"#,
                          options: .regularExpression) != nil else { return nil }
        return Money.parse(clean)
    }
}
