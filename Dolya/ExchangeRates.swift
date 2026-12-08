import Foundation

struct ExchangeRateSnapshot {
    let sourceDate: String
    let kztPerUnit: [String: Decimal]

    func rate(from source: String, to target: String) -> Decimal? {
        let sourceValue = source == "KZT" ? Decimal(1) : kztPerUnit[source]
        let targetValue = target == "KZT" ? Decimal(1) : kztPerUnit[target]
        guard let sourceValue, let targetValue, sourceValue > 0, targetValue > 0 else { return nil }
        var raw = sourceValue / targetValue
        var rounded = Decimal()
        NSDecimalRound(&rounded, &raw, 16, .plain)
        return rounded > 0 ? rounded : nil
    }
}

enum ExchangeRateError: LocalizedError {
    case badResponse
    case badFeed

    var errorDescription: String? {
        switch self {
        case .badResponse: "Не удалось получить курсы Нацбанка. Попробуйте позже."
        case .badFeed: "Нацбанк вернул данные в неожиданном формате."
        }
    }
}

enum NationalBankExchangeRates {
    static let sourceURL = URL(string: "https://nationalbank.kz/rss/rates_all.xml")!

    static func fetch() async throws -> ExchangeRateSnapshot {
        var request = URLRequest(url: sourceURL)
        request.timeoutInterval = 15
        request.cachePolicy = .useProtocolCachePolicy
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse,
              response.statusCode == 200,
              data.count <= 250_000 else { throw ExchangeRateError.badResponse }
        return try parse(data)
    }

    static func parse(_ data: Data) throws -> ExchangeRateSnapshot {
        let collector = NationalBankFeedCollector()
        let parser = XMLParser(data: data)
        parser.delegate = collector
        parser.shouldResolveExternalEntities = false
        guard parser.parse(), !collector.rates.isEmpty, let date = collector.date else {
            throw ExchangeRateError.badFeed
        }
        return ExchangeRateSnapshot(sourceDate: date, kztPerUnit: collector.rates)
    }
}

private final class NationalBankFeedCollector: NSObject, XMLParserDelegate {
    private var inItem = false
    private var element = ""
    private var content = ""
    private var item: [String: String] = [:]
    private(set) var rates: [String: Decimal] = [:]
    private(set) var date: String?

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String]) {
        if elementName == "item" {
            inItem = true
            item = [:]
        }
        element = elementName
        content = ""
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inItem { content += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        if inItem && ["title", "description", "quant", "pubDate"].contains(elementName) {
            item[elementName] = content.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if elementName == "item" {
            let code = item["title"] ?? ""
            let amountText = (item["description"] ?? "").replacingOccurrences(of: ",", with: ".")
            if code.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil,
               let amount = Decimal(string: amountText, locale: Locale(identifier: "en_US_POSIX")),
               let quantity = Decimal(string: item["quant"] ?? "", locale: Locale(identifier: "en_US_POSIX")),
               amount > 0, quantity > 0 {
                rates[code] = amount / quantity
                if date == nil { date = item["pubDate"] }
            }
            inItem = false
        }
        element = ""
        content = ""
    }
}
