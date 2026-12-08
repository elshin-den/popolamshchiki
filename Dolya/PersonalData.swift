import Foundation
import Security
import SwiftUI
import UIKit

enum PaymentMethodKind: String, Codable, CaseIterable, Identifiable {
    case card, phone, link, iban

    var id: String { rawValue }
    var title: String {
        switch self {
        case .card: "Карта"
        case .phone: "По номеру телефона"
        case .link: "Ссылка на перевод"
        case .iban: "Банковский счёт"
        }
    }
}

enum PaymentCountry: String, CaseIterable, Identifiable {
    case kazakhstan = "Казахстан"
    case russia = "Россия"

    var id: String { rawValue }
    var currencyCode: String { self == .kazakhstan ? "KZT" : "RUB" }

    static func inferred(from value: String) -> PaymentCountry {
        let normalized = value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized.contains("рос") || normalized.contains("rus") || normalized == "рф"
            ? .russia : .kazakhstan
    }
}

struct PaymentMethod: Identifiable, Codable, Equatable {
    var id = UUID()
    var title = ""
    var country = "Казахстан"
    var currencyCode = "KZT"
    var kind: PaymentMethodKind = .phone
    var details = ""

    var displayTitle: String {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? "\(kind.title) · \(country)" : name
    }

    var isValid: Bool {
        guard let selectedCountry = PaymentCountry(rawValue: country),
              currencyCode == selectedCountry.currencyCode else { return false }
        let trimmed = details.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter(\.isNumber)
        switch kind {
        case .card:
            return (12...19).contains(digits.count) &&
                trimmed.allSatisfy { $0.isNumber || $0 == " " || $0 == "-" }
        case .phone:
            return (7...15).contains(digits.count) &&
                trimmed.allSatisfy { $0.isNumber || "+-() ".contains($0) }
        case .link: return URL(string: trimmed)?.scheme?.lowercased() == "https"
        case .iban: return (15...34).contains(trimmed.filter { $0.isLetter || $0.isNumber }.count)
        }
    }
}

enum PaymentMethodStore {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "com.elshin.dolya.payment-methods",
        kSecAttrAccount as String: "personal"
    ]

    static func load() -> [PaymentMethod] {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--uitest-reset") { return [] }
        #endif
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return [] }
        return ((try? JSONDecoder().decode([PaymentMethod].self, from: data)) ?? []).map { method in
            var normalized = method
            let country = PaymentCountry.inferred(from: method.country)
            normalized.country = country.rawValue
            normalized.currencyCode = country.currencyCode
            return normalized
        }
    }

    static func save(_ methods: [PaymentMethod]) throws {
        let data = try JSONEncoder().encode(methods)
        let values: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        var status = SecItemUpdate(query as CFDictionary, values as CFDictionary)
        if status == errSecItemNotFound {
            var request = query
            request.merge(values) { _, new in new }
            status = SecItemAdd(request as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw NSError(domain: "DolyaPaymentMethods", code: Int(status),
                          userInfo: [NSLocalizedDescriptionKey: "Не удалось сохранить реквизиты в связке ключей."])
        }
    }
}

enum ReceiptPhotoStore {
    private static var directory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("receipt-photos", isDirectory: true)
    }

    static func load(for billID: UUID) -> UIImage? {
        UIImage(contentsOfFile: directory.appendingPathComponent("\(billID.uuidString).jpg").path)
    }

    static func save(_ data: Data, for billID: UUID) throws {
        guard let image = UIImage(data: data) else {
            throw NSError(domain: "DolyaReceiptPhoto", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Не удалось сохранить фото чека."])
        }
        let ratio = min(1, 1800 / max(image.size.width, image.size.height))
        let size = CGSize(width: image.size.width * ratio, height: image.size.height * ratio)
        let rendered = UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let jpeg = rendered.jpegData(compressionQuality: 0.78) else {
            throw NSError(domain: "DolyaReceiptPhoto", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Не удалось сохранить фото чека."])
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("\(billID.uuidString).jpg")
        try jpeg.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                              ofItemAtPath: url.path)
    }

    static func delete(for billID: UUID) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("\(billID.uuidString).jpg"))
    }

    static func prune(keeping billIDs: Set<UUID>) {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory,
                                                                        includingPropertiesForKeys: nil) else { return }
        for file in files where file.pathExtension == "jpg" {
            guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                  !billIDs.contains(id) else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }
}

struct CurrencyPickerSheet: View {
    let selectedCode: String
    let onSelect: (String) -> Void
    @State private var search = ""
    @Environment(\.dismiss) private var dismiss

    private var codes: [String] {
        let all = CurrencyCatalog.allCodes.sorted()
        let ordered = CurrencyCatalog.popularCodes + all.filter { !CurrencyCatalog.popularCodes.contains($0) }
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return ordered }
        return ordered.filter {
            $0.localizedCaseInsensitiveContains(query) ||
            CurrencyCatalog.label(for: $0).localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        NavigationStack {
            List(codes, id: \.self) { code in
                Button {
                    onSelect(code)
                    dismiss()
                } label: {
                    HStack {
                        Text(CurrencyCatalog.label(for: code))
                            .foregroundStyle(Brand.ink)
                        Spacer()
                        if code == selectedCode { Image(systemName: "checkmark").foregroundStyle(Brand.violet) }
                    }
                }
            }
            .searchable(text: $search, prompt: "Название или код валюты")
            .navigationTitle("Валюта")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
        }
    }
}

struct PaymentMethodsView: View {
    @State private var methods: [PaymentMethod]
    @State private var editing: PaymentMethod?
    @State private var error: String?
    let onSave: ([PaymentMethod]) throws -> Void
    @Environment(\.dismiss) private var dismiss

    init(methods: [PaymentMethod], onSave: @escaping ([PaymentMethod]) throws -> Void) {
        _methods = State(initialValue: methods)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(methods) { method in
                        Button { editing = method } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(method.displayTitle).font(.headline)
                                Text("\(method.kind.title) · \(method.currencyCode) · \(method.country)")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onDelete { methods.remove(atOffsets: $0) }
                    Button { editing = PaymentMethod() } label: {
                        Label("Добавить способ", systemImage: "plus")
                    }
                } footer: {
                    Text("Реквизиты хранятся в связке ключей этого iPhone. Не вводите срок действия карты и CVV.")
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("Способы перевода")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        do { try onSave(methods); dismiss() }
                        catch { self.error = error.localizedDescription }
                    }
                }
            }
            .sheet(item: $editing) { method in
                PaymentMethodEditor(method: method) { updated in
                    if let index = methods.firstIndex(where: { $0.id == updated.id }) {
                        methods[index] = updated
                    } else { methods.append(updated) }
                }
            }
        }
    }
}

private struct PaymentMethodEditor: View {
    @State private var method: PaymentMethod
    let onSave: (PaymentMethod) -> Void
    @Environment(\.dismiss) private var dismiss

    init(method: PaymentMethod, onSave: @escaping (PaymentMethod) -> Void) {
        var normalized = method
        let country = PaymentCountry.inferred(from: method.country)
        normalized.country = country.rawValue
        normalized.currencyCode = country.currencyCode
        _method = State(initialValue: normalized)
        self.onSave = onSave
    }

    private var countryBinding: Binding<String> {
        Binding(get: { method.country }, set: { selected in
            guard let country = PaymentCountry(rawValue: selected) else { return }
            if method.country != country.rawValue { method.details = "" }
            method.country = country.rawValue
            method.currencyCode = country.currencyCode
        })
    }

    private var availableKinds: [PaymentMethodKind] {
        let common: [PaymentMethodKind] = [.phone, .card]
        return common.contains(method.kind) ? common : common + [method.kind]
    }

    private var detailsPrompt: String {
        switch method.kind {
        case .phone: "Номер телефона"
        case .card: "Номер карты"
        case .link: "Ссылка на перевод"
        case .iban: "Номер счёта"
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Название (необязательно)", text: $method.title)
                Picker("Страна", selection: countryBinding) {
                    ForEach(PaymentCountry.allCases) { country in
                        Text(country.rawValue).tag(country.rawValue)
                    }
                }
                .pickerStyle(.menu)
                Picker("Перевод", selection: $method.kind) {
                    ForEach(availableKinds) { kind in
                        Text(kind == .phone ? "Телефон" : kind.title).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                HStack {
                    Text("Валюта перевода")
                    Spacer()
                    Text(method.currencyCode).foregroundStyle(.secondary)
                }
                TextField(detailsPrompt, text: $method.details)
                    .textInputAutocapitalization(method.kind == .iban ? .characters : .never)
                    .autocorrectionDisabled()
                    .keyboardType(method.kind == .phone ? .phonePad :
                                  method.kind == .card ? .numberPad : .default)
                Text("При смене страны или способа перевода номер нужно ввести заново.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("Для другой валюты приложение загрузит курс Нацбанка при выборе этого способа в чеке. Курс можно поправить вручную.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .navigationTitle("Способ перевода")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { onSave(method); dismiss() }.disabled(!method.isValid)
                }
            }
            .onChange(of: method.kind) { oldValue, newValue in
                if oldValue != newValue { method.details = "" }
            }
        }
    }
}
