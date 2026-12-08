import Foundation
import Security
import UIKit

enum OpenAIKeyStore {
    private static let service = "com.elshin.dolya.openai-api"
    private static let account = "personal"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func load() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static var hasKey: Bool { load() != nil }

    static func save(_ input: String) throws {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.hasPrefix("sk-"), key.count > 20 else {
            throw OpenAIReceiptError.invalidKey
        }
        let data = Data(key.utf8)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            var newItem = query
            newItem.merge(attributes) { _, new in new }
            status = SecItemAdd(newItem as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw OpenAIReceiptError.keychain(status) }
    }

    static func delete() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw OpenAIReceiptError.keychain(status)
        }
    }
}

enum OpenAIReceiptError: LocalizedError {
    case missingKey
    case invalidKey
    case keychain(OSStatus)
    case invalidPhoto
    case network
    case unauthorized
    case limited
    case server(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .missingKey: "Добавьте ключ OpenAI в параметрах чека."
        case .invalidKey: "Проверьте формат ключа OpenAI."
        case .keychain: "Не удалось сохранить ключ в связке ключей iPhone."
        case .invalidPhoto: "Не удалось подготовить фотографию чека."
        case .network: "Нет связи с OpenAI. Проверьте интернет и повторите."
        case .unauthorized: "OpenAI отклонил ключ. Проверьте его в параметрах чека."
        case .limited: "OpenAI временно ограничил запросы или исчерпан доступный баланс."
        case .server(let code): "OpenAI не обработал чек (HTTP \(code)). Попробуйте снова."
        case .invalidResponse: "Не удалось разобрать ответ OpenAI. Попробуйте ещё раз."
        }
    }
}

private struct OpenAIResponse: Decodable {
    struct Output: Decodable {
        struct Content: Decodable {
            let type: String
            let text: String?
        }
        let type: String
        let content: [Content]?
    }
    let status: String
    let output: [Output]
}

private struct OpenAIRawReceipt: Decodable {
    struct Item: Decodable {
        let name: String
        let quantity: Int
        let amountText: String
    }
    struct Charge: Decodable {
        let title: String
        let amountText: String
    }
    let items: [Item]
    let adjustments: [Charge]
    let printedTotalText: String?
    let currencyCode: String?
    let warnings: [String]
}

enum OpenAIReceiptScanner {
    private static let endpoint = URL(string: "https://api.openai.com/v1/responses")!
    private static let prompt = """
        Read the single main restaurant/shop receipt in the image. Extract the
        actual purchased line items and the printed amount for each full line. Read
        Russian, Turkish, English and other languages as printed. Join continuation
        lines into the preceding item name; preserve the complete name. Use the final
        line amount, not a unit price, when both are shown. If an integer item count is
        printed, return it as quantity; otherwise use 1. For weight or volume quantities
        such as 2,300 kg, keep that text in the name and use quantity 1. Discounts and
        service charges that change the payable amount belong in adjustments. Do not
        include subtotals, already-included tax, cash/card payments, change, or loyalty
        points as purchased items. Return the final printed payable total when visible.
        If the final payable-total line is hidden but a preceding clear "Всего"/
        "Total"/"Toplam" line shows the same payable amount and there is no later
        discount or surcharge, use that visible amount and mention the ambiguity.
        Copy amounts as decimal strings exactly as printed, including punctuation.
        For an adjustment, prefix discounts with a minus sign and surcharges with a
        plus sign even if the printed line omits the sign.
        Never invent obscured items, names, quantities, amounts or totals to make the
        arithmetic match. Note unreadable/cut-off portions in warnings. If the photo
        contains multiple receipts, use only the most prominent complete receipt.
        Return currency_code as a three-letter ISO 4217 code when identifiable,
        including KZT for tenge. Otherwise return null.
        """

    private static var receiptSchema: [String: Any] {
        let amount: [String: Any] = ["type": "string"]
        let item: [String: Any] = [
            "type": "object",
            "properties": ["name": ["type": "string"],
                           "quantity": ["type": "integer"],
                           "amount_text": amount],
            "required": ["name", "quantity", "amount_text"],
            "additionalProperties": false
        ]
        let charge: [String: Any] = [
            "type": "object",
            "properties": ["title": ["type": "string"], "amount_text": amount],
            "required": ["title", "amount_text"],
            "additionalProperties": false
        ]
        return [
            "type": "object",
            "properties": [
                "items": ["type": "array", "items": item],
                "adjustments": ["type": "array", "items": charge],
                "printed_total_text": ["type": ["string", "null"]],
                "currency_code": ["type": ["string", "null"]],
                "warnings": ["type": "array", "items": ["type": "string"]]
            ],
            "required": ["items", "adjustments", "printed_total_text", "currency_code", "warnings"],
            "additionalProperties": false
        ]
    }

    static func scan(imageData: Data, assumedCurrency: String = "KZT") async throws -> ScannedReceipt {
        guard let key = OpenAIKeyStore.load(), !key.isEmpty else { throw OpenAIReceiptError.missingKey }
        guard let image = UIImage(data: imageData),
              let jpeg = image.jpegData(compressionQuality: 0.88),
              !jpeg.isEmpty, jpeg.count < 20_000_000 else { throw OpenAIReceiptError.invalidPhoto }
        let encoded = jpeg.base64EncodedString()
        let payload: [String: Any] = [
            "model": "gpt-6.1-sol",
            "store": false,
            "reasoning": ["effort": "medium"],
            "max_output_tokens": 10000,
            "input": [["role": "user", "content": [
                ["type": "input_text", "text": prompt],
                ["type": "input_image", "image_url": "data:image/jpeg;base64,\(encoded)",
                 "detail": "original"]
            ]]],
            "text": ["format": ["type": "json_schema", "name": "receipt_extraction",
                                "strict": true, "schema": receiptSchema]]
        ]
        guard JSONSerialization.isValidJSONObject(payload) else { throw OpenAIReceiptError.invalidResponse }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.timeoutInterval = 180
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 180
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw OpenAIReceiptError.network
        }
        guard let http = response as? HTTPURLResponse else { throw OpenAIReceiptError.invalidResponse }
        switch http.statusCode {
        case 200: break
        case 401, 403: throw OpenAIReceiptError.unauthorized
        case 429: throw OpenAIReceiptError.limited
        default: throw OpenAIReceiptError.server(http.statusCode)
        }
        guard let envelope = try? JSONDecoder().decode(OpenAIResponse.self, from: data),
              envelope.status == "completed",
              let text = envelope.output.lazy.filter({ $0.type == "message" })
                .flatMap({ $0.content ?? [] }).first(where: { $0.type == "output_text" })?.text,
              let receipt = try? decodeReceipt(text) else { throw OpenAIReceiptError.invalidResponse }
        return normalize(receipt, assumedCurrency: assumedCurrency)
    }

    private static func decodeReceipt(_ text: String) throws -> OpenAIRawReceipt {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(OpenAIRawReceipt.self, from: Data(text.utf8))
    }

    private static func amount(_ text: String, currency: String) -> Int? {
        let cleaned = text.replacingOccurrences(of: "−", with: "-")
            .filter { $0.isNumber || $0 == "," || $0 == "." || $0 == "-" }
        return Money.parse(cleaned, currency: currency)
    }

    private static func normalize(_ raw: OpenAIRawReceipt, assumedCurrency: String) -> ScannedReceipt {
        let recognizedCurrency = CurrencyCatalog.normalized(raw.currencyCode)
        let currency = recognizedCurrency ?? assumedCurrency
        var reasons = raw.warnings.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        var items: [LineItem] = []
        for row in raw.items {
            let name = row.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            guard let total = amount(row.amountText, currency: currency) else {
                reasons.append("Не удалось прочитать цену позиции «\(name)».")
                continue
            }
            if total != 0 { items.append(LineItem(name: name, quantity: max(1, row.quantity), totalMinor: total)) }
        }
        var adjustments: [Adjustment] = []
        for row in raw.adjustments {
            let title = row.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { continue }
            guard let value = amount(row.amountText, currency: currency) else {
                reasons.append("Не удалось прочитать скидку или сбор «\(title)».")
                continue
            }
            adjustments.append(Adjustment(title: title, amountMinor: value))
        }
        let printed = raw.printedTotalText.flatMap { amount($0, currency: currency) }
        let calculated = items.reduce(0) { $0 + $1.totalMinor } +
            adjustments.reduce(0) { $0 + $1.amountMinor }
        if printed == nil { reasons.append("Напечатанный итог не найден: проверьте, что низ чека виден на фото.") }
        else if printed != calculated { reasons.append("Сумма позиций расходится с итогом чека.") }
        let isLow = printed == nil || printed != calculated || items.isEmpty ||
            reasons.contains(where: { $0.hasPrefix("Не удалось прочитать") })
        if reasons.isEmpty { reasons.append("Проверьте названия и цены: совпадение итога не исключает ошибок в строках.") }
        return ScannedReceipt(items: items, adjustments: adjustments, totalMinor: printed,
                              currencyCode: recognizedCurrency, recognizedLines: [],
                              assessment: ScanAssessment(confidence: isLow ? .low : .medium,
                                                         reasons: reasons))
    }
}
