import SwiftUI

struct ParticipantEditor: View {
    @State private var participant: Participant
    var onSave: (Participant) -> Void
    @Environment(\.dismiss) private var dismiss

    init(participant: Participant, onSave: @escaping (Participant) -> Void) {
        _participant = State(initialValue: participant)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Имя участника", text: $participant.name)
                    .textInputAutocapitalization(.words)
            }
            .navigationTitle("Участник")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        participant.name = participant.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        onSave(participant)
                        dismiss()
                    }
                    .disabled(participant.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct LineEditor: View {
    @State private var item: LineItem
    @State private var priceText: String
    private let initialSplitMode: SplitMode
    private let splitModeLocked: Bool
    private let distributionLocked: Bool
    let participants: [Participant]
    let currencyCode: String
    var onEditDistribution: (() -> Void)?
    var onSave: (LineItem) -> Void
    @Environment(\.dismiss) private var dismiss

    init(item: LineItem, participants: [Participant], currencyCode: String, distributionLocked: Bool = false,
         onEditDistribution: (() -> Void)? = nil,
         onSave: @escaping (LineItem) -> Void) {
        _item = State(initialValue: item)
        _priceText = State(initialValue: item.totalMinor == 0 ? "" : Money.editable(item.totalMinor, currency: currencyCode))
        initialSplitMode = item.splitMode
        splitModeLocked = item.allocatedUnits > 0 || item.allocatedShares > 0
        self.distributionLocked = distributionLocked
        self.participants = participants
        self.currencyCode = currencyCode
        self.onEditDistribution = onEditDistribution
        self.onSave = onSave
    }

    private var parsedPrice: Int? { Money.parse(priceText, currency: currencyCode) }
    private var isValid: Bool {
        !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        item.quantity > 0 && (parsedPrice ?? -1) >= 0 &&
        (!splitModeLocked || item.splitMode == initialSplitMode) &&
        (item.splitMode != .units || item.allocatedUnits <= item.quantity) &&
        (item.splitMode != .equal || item.allocatedShares <= item.totalShares)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Позиция чека") {
                    TextField("Название", text: $item.name)
                    Stepper("Количество: \(item.quantity)", value: $item.quantity, in: 1...99)
                    HStack {
                        Text(item.quantity == 1 ? "Стоимость блюда" : "Стоимость всей строки")
                        Spacer()
                        TextField(Money.editable(0, currency: currencyCode), text: $priceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 100)
                        if !priceText.isEmpty {
                            Button {
                                priceText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Очистить стоимость")
                        }
                        Text(currencyCode)
                    }
                    Text("Если в чеке несколько одинаковых блюд, укажите их общую стоимость. После сохранения появится отдельная карточка для каждого.")
                        .font(.caption).foregroundStyle(.secondary)
                }

                if distributionLocked {
                    Section("Распределение") {
                        Text(item.splitMode == .units ? "Сейчас: по штукам" : "Сейчас: по долям")
                        Text("Доли и порции меняются в редакторе распределения. Название, количество и стоимость можно исправить здесь.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let onEditDistribution {
                            Button("Изменить доли и порции") {
                                onEditDistribution()
                                saveItem()
                            }
                            .disabled(!isValid)
                        }
                    }
                } else {
                    Section("Как разделить") {
                        if splitModeLocked {
                            Text(item.splitMode == .units ? "Сейчас: по штукам" : "Сейчас: по долям")
                            Text("После первого назначения способ деления фиксируется. Когда распределите весь чек, его можно изменить через «Изменить распределение».")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        } else if item.quantity > 1 {
                            Text("После сохранения каждое блюдо появится отдельно. Затем любое из них можно разделить на доли.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Picker("Способ", selection: $item.splitMode) {
                                Text("По штукам").tag(SplitMode.units)
                                Text("По долям").tag(SplitMode.equal)
                            }
                            .pickerStyle(.segmented)
                            .onChange(of: item.splitMode) { oldMode, newMode in
                                if oldMode == .units && newMode == .equal && item.shareCount == nil {
                                    item.shareCount = 2
                                }
                            }
                        }
                        if item.quantity > 1 {
                            EmptyView()
                        } else if item.splitMode == .units && participants.isEmpty {
                            Text("Добавьте участников, чтобы распределить блюдо.")
                                .foregroundStyle(.secondary)
                        } else if item.splitMode == .units {
                            Text("Кто забрал блюдо, выбирается на его карточке. Для готового чека откройте «Изменить распределение».")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Stepper("Всего равных долей: \(item.totalShares)", value: shareCountBinding,
                                    in: max(1, item.allocatedShares)...99)
                            Text("Участники берут и возвращают свои доли на карточке позиции. Число долей можно изменить позже.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Позиция")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") { saveItem() }
                    .disabled(!isValid)
                }
            }
        }
    }

    private func saveItem() {
        item.name = item.name.trimmingCharacters(in: .whitespacesAndNewlines)
        item.totalMinor = parsedPrice ?? 0
        if item.splitMode == .equal {
            item.shareCount = item.totalShares
            item.unitShares = []
        } else {
            item.equalParticipantIDs = []
            item.shareCount = nil
        }
        onSave(item)
        dismiss()
    }

    private var shareCountBinding: Binding<Int> {
        Binding(get: { item.totalShares }, set: { item.shareCount = max(item.allocatedShares, $0) })
    }
}

struct ShareSetupEditor: View {
    let item: LineItem
    @State private var count: Int
    var onSave: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    init(item: LineItem, onSave: @escaping (Int) -> Void) {
        self.item = item
        self.onSave = onSave
        _count = State(initialValue: item.splitMode == .equal ? item.totalShares : 2)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(item.name) {
                    Stepper("Всего равных долей: \(count)", value: $count,
                            in: (item.splitMode == .equal ? max(1, item.allocatedShares) : 1)...99)
                    Text("Это число задаётся один раз для всей позиции. Каждый участник затем берёт нужное количество долей кнопкой +.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if item.splitMode == .equal && item.allocatedShares > 0 {
                        Text("Уже взято: \(item.allocatedShares) из \(item.totalShares). Чтобы уменьшить общее число сильнее, сначала верните лишние доли.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Разделить на доли")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        onSave(count)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct AdjustmentEditor: View {
    @State private var adjustment: Adjustment
    @State private var amountText: String
    let currencyCode: String
    var onSave: (Adjustment) -> Void
    @Environment(\.dismiss) private var dismiss

    init(adjustment: Adjustment, currencyCode: String, onSave: @escaping (Adjustment) -> Void) {
        _adjustment = State(initialValue: adjustment)
        _amountText = State(initialValue: adjustment.amountMinor == 0 ? "" : Money.editable(adjustment.amountMinor, currency: currencyCode))
        self.currencyCode = currencyCode
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Например, скидка или сервис", text: $adjustment.title)
                TextField("Сумма в \(currencyCode)", text: $amountText)
                    .keyboardType(.numbersAndPunctuation)
                Text("Скидку вводите со знаком минус, сбор или чаевые — со знаком плюс.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .navigationTitle("Скидка или сбор")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        adjustment.title = adjustment.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        adjustment.amountMinor = Money.parse(amountText, currency: currencyCode) ?? 0
                        onSave(adjustment)
                        dismiss()
                    }
                    .disabled(adjustment.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              Money.parse(amountText, currency: currencyCode) == nil)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct BillSettingsEditor: View {
    @State private var bill: Bill
    @Binding var paymentMethods: [PaymentMethod]
    let onSave: (Bill) -> Void
    @State private var totalText = ""
    @State private var rateDrafts: [String: String] = [:]
    @State private var rateOrigins: [String: CurrencyConversionRate] = [:]
    @State private var rateStatus: String?
    @State private var loadingRates = false
    @State private var showCurrencyPicker = false
    @State private var showPaymentMethods = false
    @State private var pendingCurrency: String?
    @State private var settingsError: String?
    @State private var keyDraft = ""
    @State private var hasSavedKey = false
    @State private var keyStatus: String?
    @AppStorage("ocrLanguage") private var ocrLanguage = OCRLanguage.automatic.rawValue
    @AppStorage("recognitionEngine") private var recognitionEngine = RecognitionEngine.defaultValue.rawValue
    @Environment(\.dismiss) private var dismiss

    init(bill: Bill, paymentMethods: Binding<[PaymentMethod]>, onSave: @escaping (Bill) -> Void) {
        _bill = State(initialValue: bill)
        _paymentMethods = paymentMethods
        _totalText = State(initialValue: bill.receiptTotalMinor.map {
            Money.editable($0, currency: bill.currencyCode)
        } ?? "")
        _rateDrafts = State(initialValue: Dictionary(uniqueKeysWithValues: bill.conversionRates.map {
            ($0.targetCurrencyCode, NSDecimalNumber(decimal: $0.targetPerReceiptUnit).stringValue)
        }))
        _rateOrigins = State(initialValue: Dictionary(uniqueKeysWithValues: bill.conversionRates.map {
            ($0.targetCurrencyCode, $0)
        }))
        self.onSave = onSave
    }

    private var targetCurrencies: [String] {
        Set(paymentMethods.map(\.currencyCode).filter { $0 != bill.currencyCode }).sorted()
    }

    private var hasInvalidRate: Bool {
        targetCurrencies.contains { code in
            let text = rateDrafts[code] ?? ""
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && Self.parseRate(text) == nil
        }
    }

    private var rateRequestID: String {
        ([bill.currencyCode] + targetCurrencies).joined(separator: ":")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Чек") {
                    TextField("Название чека", text: $bill.title)
                    Picker("Распознавание", selection: $recognitionEngine) {
                        ForEach(RecognitionEngine.available, id: \.rawValue) { engine in
                            Text(engine.title).tag(engine.rawValue)
                        }
                    }
                    Button { showCurrencyPicker = true } label: {
                        HStack {
                            Text("Валюта чека")
                            Spacer()
                            Text(bill.currencyCode).foregroundStyle(.secondary)
                        }
                    }
                    Picker("Язык чека", selection: $ocrLanguage) {
                        ForEach(OCRLanguage.allCases, id: \.rawValue) { language in
                            Text(language.title).tag(language.rawValue)
                        }
                    }
                    TextField("Итог на чеке", text: $totalText)
                        .keyboardType(.decimalPad)
                    Text("Если итог указан, приложение проверит, совпадает ли он с суммой позиций, скидок и сборов.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("OpenAI") {
                    Text(hasSavedKey ? "Ключ сохранён на этом устройстве" : "Добавьте личный API-ключ для распознавания через GPT‑6.1 Sol")
                        .font(.subheadline)
                    SecureField("Вставьте API-ключ", text: $keyDraft)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button(hasSavedKey ? "Заменить ключ" : "Сохранить ключ") {
                        do {
                            try OpenAIKeyStore.save(keyDraft)
                            keyDraft = ""
                            hasSavedKey = true
                            keyStatus = "Ключ сохранён. Можно сканировать чек."
                        } catch { keyStatus = error.localizedDescription }
                    }
                    .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if hasSavedKey {
                        Button("Удалить ключ", role: .destructive) {
                            do {
                                try OpenAIKeyStore.delete()
                                hasSavedKey = false
                                keyDraft = ""
                                keyStatus = "Ключ удалён."
                            } catch { keyStatus = error.localizedDescription }
                        }
                    }
                    if let keyStatus { Text(keyStatus).font(.caption).foregroundStyle(.secondary) }
                    Text("Ключ хранится в связке ключей этого iPhone. Фото отправляется напрямую в OpenAI только при выборе GPT‑6.1 Sol.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Реквизиты") {
                    ForEach(paymentMethods) { method in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(method.displayTitle)
                            Text("\(method.currencyCode) · \(method.country)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button("Управлять реквизитами") { showPaymentMethods = true }
                    Text("Все сохранённые способы перевода попадут в общий расчёт.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !targetCurrencies.isEmpty {
                    Section("Курс для перевода") {
                        ForEach(targetCurrencies, id: \.self) { code in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("1 \(bill.currencyCode) =")
                                    TextField("Курс", text: rateBinding(for: code))
                                        .keyboardType(.decimalPad)
                                        .multilineTextAlignment(.trailing)
                                    Text(code)
                                }
                                if let origin = rateOrigins[code] {
                                    Text(origin.sourceLabel)
                                        .font(.caption).foregroundStyle(.secondary)
                                } else if rateDrafts[code, default: ""].isEmpty && !loadingRates {
                                    Text("Нет курса. Можно указать вручную.")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        Button(loadingRates ? "Загружаем курсы…" : "Подставить курс Нацбанка") {
                            Task { await loadRates(replaceManual: true) }
                        }
                        .disabled(loadingRates)
                        if let rateStatus {
                            Text(rateStatus).font(.caption).foregroundStyle(.secondary)
                        }
                        Text("Курс Нацбанка справочный: банк при переводе может использовать другой. Курс можно поправить вручную; сумма исходного чека не изменится.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let settingsError { Text(settingsError).foregroundStyle(.red) }
            }
            .navigationTitle("Параметры чека")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") {
                        bill.title = bill.title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if bill.title.isEmpty { bill.title = "Чек" }
                        bill.receiptTotalMinor = totalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil :
                            Money.parse(totalText, currency: bill.currencyCode)
                        bill.conversionRates = targetCurrencies.compactMap { code in
                            let text = rateDrafts[code] ?? ""
                            guard let rate = Self.parseRate(text) else { return nil }
                            return CurrencyConversionRate(targetCurrencyCode: code, targetPerReceiptUnit: rate,
                                                          source: rateOrigins[code]?.source,
                                                          sourceDate: rateOrigins[code]?.sourceDate)
                        }
                        onSave(bill)
                        dismiss()
                    }
                    .disabled(loadingRates || hasInvalidRate ||
                              (!totalText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                               Money.parse(totalText, currency: bill.currencyCode) == nil))
                }
            }
            .onAppear {
                hasSavedKey = OpenAIKeyStore.hasKey
            }
            .task(id: rateRequestID) {
                if !targetCurrencies.isEmpty { await loadRates(replaceManual: false) }
            }
            .sheet(isPresented: $showCurrencyPicker) {
                CurrencyPickerSheet(selectedCode: bill.currencyCode) { code in
                    guard code != bill.currencyCode else { return }
                    if bill.items.isEmpty && bill.adjustments.isEmpty {
                        changeCurrency(to: code)
                    } else { pendingCurrency = code }
                }
            }
            .sheet(isPresented: $showPaymentMethods) {
                PaymentMethodsView(methods: paymentMethods) { updated in
                    try PaymentMethodStore.save(updated)
                    paymentMethods = updated
                }
            }
            .confirmationDialog("Изменить валюту чека?", isPresented: Binding(
                get: { pendingCurrency != nil },
                set: { if !$0 { pendingCurrency = nil } }
            )) {
                Button("Изменить валюту") {
                    if let pendingCurrency { changeCurrency(to: pendingCurrency) }
                    pendingCurrency = nil
                }
            } message: {
                Text("Числа в позициях останутся теми же; при переходе к валюте с другим числом дробных знаков суммы округлятся. Это не обмен валюты.")
            }
        }
    }

    private static func parseRate(_ input: String) -> Decimal? {
        let cleaned = input.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !cleaned.isEmpty,
              cleaned.range(of: #"^\d+(?:\.\d{1,16})?$"#, options: .regularExpression) != nil,
              let rate = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")),
              rate > 0 else { return nil }
        return rate
    }

    private func rateBinding(for code: String) -> Binding<String> {
        Binding(get: { rateDrafts[code] ?? "" }, set: {
            rateDrafts[code] = $0
            rateOrigins[code] = nil
        })
    }

    @MainActor private func loadRates(replaceManual: Bool) async {
        guard !targetCurrencies.isEmpty else { return }
        loadingRates = true
        rateStatus = nil
        defer { loadingRates = false }
        do {
            let snapshot = try await NationalBankExchangeRates.fetch()
            var unavailable: [String] = []
            for code in targetCurrencies {
                guard let rate = snapshot.rate(from: bill.currencyCode, to: code) else {
                    unavailable.append(code)
                    continue
                }
                if replaceManual || rateDrafts[code, default: ""].isEmpty || rateOrigins[code]?.source == "NBK" {
                    rateDrafts[code] = NSDecimalNumber(decimal: rate).stringValue
                    rateOrigins[code] = CurrencyConversionRate(targetCurrencyCode: code,
                                                               targetPerReceiptUnit: rate,
                                                               source: "NBK", sourceDate: snapshot.sourceDate)
                }
            }
            rateStatus = unavailable.isEmpty
                ? "Курсы Нацбанка от \(snapshot.sourceDate)."
                : "Нет курса Нацбанка для \(unavailable.joined(separator: ", ")). Укажите его вручную."
        } catch {
            rateStatus = "Не удалось обновить курсы: \(error.localizedDescription)"
        }
    }

    private func changeCurrency(to code: String) {
        do {
            try bill.changeCurrencyLabel(to: code)
            rateDrafts = [:]
            rateOrigins = [:]
            totalText = bill.receiptTotalMinor.map { Money.editable($0, currency: bill.currencyCode) } ?? ""
            settingsError = nil
        } catch { settingsError = error.localizedDescription }
    }
}

struct ResultsView: View {
    @Binding var bill: Bill
    @Binding var paymentMethods: [PaymentMethod]
    @State private var showAllocationEditor = false
    @State private var showShareSetup = false
    @State private var transferParticipant: Participant?
    @Environment(\.dismiss) private var dismiss
    private var summary: BillSummary { BillCalculator.summary(for: bill) }
    private var allocationIsComplete: Bool { AllocationValidator.saveBlockReason(for: bill) == nil }
    private var calculationIsReady: Bool { summary.isReady && allocationIsComplete }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Общий счёт")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.8))
                        Text(Money.display(summary.totalMinor, currency: bill.currencyCode))
                            .font(.system(size: 36, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                        Text(calculationIsReady ? "Расчёт готов" : "Расчёт ещё нужно проверить")
                            .font(.subheadline.bold())
                            .foregroundStyle(.white)
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Brand.violet.gradient, in: RoundedRectangle(cornerRadius: 24))

                    if bill.items.isEmpty {
                        warning("Добавьте хотя бы одну позицию.")
                    }
                    if summary.unassignedUnits > 0 {
                        warning("Осталось распределить \(summary.unassignedUnits) порций или долей на \(Money.display(summary.unassignedMinor, currency: bill.currencyCode)).")
                    }
                    if summary.overallocatedUnits > 0 {
                        warning("Распределено больше порций, чем есть в чеке. Проверьте позиции.")
                    }
                    if summary.unassignedUnits == 0 && summary.unassignedMinor != 0 {
                        warning("Не удалось распределить \(Money.display(summary.unassignedMinor, currency: bill.currencyCode)) скидок или сборов. Проверьте стоимость позиций и корректировки.")
                    }
                    if summary.differenceMinor != 0 {
                        warning("Сумма позиций отличается от итога чека на \(Money.display(summary.differenceMinor, currency: bill.currencyCode)).")
                    }
                    ForEach(AllocationValidator.issues(for: bill)) { issue in
                        warning("«\(issue.itemName)»: \(issue.message)")
                    }

                    if allocationIsComplete || (bill.distributionLocked && !bill.items.isEmpty && !bill.participants.isEmpty) {
                        Button { showAllocationEditor = true } label: {
                            Label("Изменить распределение", systemImage: "person.2.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                        }
                        .buttonStyle(.bordered)
                    } else if !bill.items.isEmpty && !bill.participants.isEmpty {
                        Text("Сначала распределите все позиции на основном экране. После этого их можно будет изменить здесь.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }

                    ForEach(bill.participants) { person in
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Text(person.name)
                                    .font(.title3.bold())
                                Spacer()
                                Text(Money.display(summary.amounts[person.id, default: 0], currency: bill.currencyCode))
                                    .font(.title3.bold())
                            }
                            ForEach(bill.items) { item in
                                let amount = itemAmount(item, for: person.id)
                                if amount != 0 {
                                    HStack {
                                        Text(item.name).foregroundStyle(.secondary)
                                        Spacer()
                                        Text(Money.display(amount, currency: bill.currencyCode))
                                    }
                                    .font(.subheadline)
                                }
                            }
                            let adjustmentShare = summary.amounts[person.id, default: 0] -
                                bill.items.reduce(0) { $0 + itemAmount($1, for: person.id) }
                            if adjustmentShare != 0 {
                                HStack {
                                    Text("Скидки и сборы").foregroundStyle(.secondary)
                                    Spacer()
                                    Text(Money.display(adjustmentShare, currency: bill.currencyCode))
                                }
                                .font(.subheadline)
                            }
                            if !paymentMethods.isEmpty {
                                Button("Варианты перевода") { transferParticipant = person }
                                    .font(.subheadline.bold())
                            }
                        }
                        .padding(18)
                        .background(.white, in: RoundedRectangle(cornerRadius: 20))
                    }
                }
                .padding(20)
            }
            .background(Brand.cream)
            .safeAreaInset(edge: .bottom) {
                if calculationIsReady {
                    Button { showShareSetup = true } label: {
                        Label("Отправить расчёт", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.violet)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.regularMaterial)
                }
            }
            .navigationTitle("Итоги")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
            .sheet(isPresented: $showAllocationEditor) {
                DistributionReviewEditor(bill: bill) { updated in
                    var normalized = updated
                    normalized.expandSeparateInstances()
                    bill = normalized
                    showAllocationEditor = false
                }
            }
            .sheet(item: $transferParticipant) { person in
                TransferOptionsView(person: person, bill: bill, methods: paymentMethods)
            }
            .sheet(isPresented: $showShareSetup) {
                ShareSetupView(bill: $bill, paymentMethods: $paymentMethods)
            }
        }
    }

    private func warning(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle.fill")
            .font(.subheadline)
            .foregroundStyle(Brand.ink)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.coral.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
    }

    private func itemAmount(_ item: LineItem, for id: UUID) -> Int {
        var single = bill
        single.items = [item]
        single.adjustments = []
        single.receiptTotalMinor = nil
        return BillCalculator.summary(for: single).amounts[id, default: 0]
    }

}

private struct ShareSetupView: View {
    @Binding var bill: Bill
    @Binding var paymentMethods: [PaymentMethod]
    @State private var showPaymentMethods = false
    @State private var showBillSettings = false
    @State private var loadingRates = false
    @State private var rateStatus: String?
    @Environment(\.dismiss) private var dismiss

    private var offered: [PaymentMethod] {
        paymentMethods
    }

    private var missingCurrencies: [String] {
        Set(offered.map(\.currencyCode).filter { code in
            code != bill.currencyCode && !bill.conversionRates.contains {
                $0.targetCurrencyCode == code && $0.targetPerReceiptUnit > 0
            }
        }).sorted()
    }

    private var rateRequestID: String {
        ([bill.currencyCode] + missingCurrencies).joined(separator: ":")
    }

    private var canShare: Bool {
        !offered.isEmpty && offered.allSatisfy(\.isValid) &&
            missingCurrencies.isEmpty && !loadingRates
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Реквизиты для всех") {
                    ForEach(paymentMethods) { method in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(method.displayTitle)
                            Text("\(method.kind.title) · \(method.country) · \(method.currencyCode)")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Button(paymentMethods.isEmpty ? "Добавить реквизиты" : "Добавить или изменить реквизиты") {
                        showPaymentMethods = true
                    }
                    if offered.contains(where: { !$0.isValid }) {
                        Text("Проверьте реквизиты: номер телефона или карты заполнен некорректно.")
                            .font(.caption).foregroundStyle(Brand.coral)
                    }
                }

                if !missingCurrencies.isEmpty {
                    Section("Курс перевода") {
                        Text(loadingRates ? "Загружаем курсы Нацбанка…" :
                                "Нет курса для \(missingCurrencies.joined(separator: ", ")).")
                        Button("Настроить курс") { showBillSettings = true }
                    }
                }
                if let rateStatus {
                    Text(rateStatus).font(.caption).foregroundStyle(.secondary)
                }

                if canShare {
                    Section("Что получат друзья") {
                        Text(ShareMessageBuilder.text(for: bill, methods: offered))
                            .font(.subheadline)
                            .textSelection(.enabled)
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if canShare {
                    ShareLink(item: ShareMessageBuilder.text(for: bill, methods: offered)) {
                        Label("Отправить суммы и реквизиты", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.violet)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(.regularMaterial)
                }
            }
            .navigationTitle("Перед отправкой")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
            .task(id: rateRequestID) {
                if !missingCurrencies.isEmpty { await loadRates() }
            }
            .sheet(isPresented: $showPaymentMethods) {
                PaymentMethodsView(methods: paymentMethods) { updated in
                    try PaymentMethodStore.save(updated)
                    paymentMethods = updated
                }
            }
            .sheet(isPresented: $showBillSettings) {
                BillSettingsEditor(bill: bill, paymentMethods: $paymentMethods) { bill = $0 }
            }
        }
    }

    @MainActor private func loadRates() async {
        loadingRates = true
        rateStatus = nil
        defer { loadingRates = false }
        do {
            let snapshot = try await NationalBankExchangeRates.fetch()
            for code in missingCurrencies {
                guard let rate = snapshot.rate(from: bill.currencyCode, to: code) else { continue }
                bill.conversionRates.removeAll { $0.targetCurrencyCode == code }
                bill.conversionRates.append(CurrencyConversionRate(targetCurrencyCode: code,
                                                                   targetPerReceiptUnit: rate,
                                                                   source: "NBK", sourceDate: snapshot.sourceDate))
            }
            if !missingCurrencies.isEmpty {
                rateStatus = "Для \(missingCurrencies.joined(separator: ", ")) нет курса Нацбанка. Укажите его вручную."
            }
        } catch {
            rateStatus = "Не удалось загрузить курсы: \(error.localizedDescription)"
        }
    }
}

private enum ShareMessageBuilder {
    static func text(for bill: Bill, methods: [PaymentMethod]) -> String {
        let summary = BillCalculator.summary(for: bill)
        var lines = ["\(bill.title) — \(Money.display(summary.totalMinor, currency: bill.currencyCode))", ""]
        for person in bill.participants {
            let amount = Money.display(summary.amounts[person.id, default: 0], currency: bill.currencyCode)
            lines.append("\(person.name): \(amount)")
        }
        lines.append("")
        lines.append("Куда переводить:")
        for method in methods {
            lines.append("\(method.displayTitle) (\(method.country), \(method.currencyCode)): \(method.details)")
        }
        for currency in Set(methods.map(\.currencyCode)).sorted() where currency != bill.currencyCode {
            guard let rate = bill.conversionRates.first(where: { $0.targetCurrencyCode == currency }) else { continue }
            lines.append("")
            lines.append("Суммы для перевода в \(currency) (\(rate.sourceLabel)):")
            for person in bill.participants {
                let sourceAmount = summary.amounts[person.id, default: 0]
                if let amount = Money.converted(sourceAmount, from: bill.currencyCode,
                                                to: currency, at: rate.targetPerReceiptUnit) {
                    lines.append("\(person.name): \(Money.display(amount, currency: currency))")
                }
            }
        }
        return lines.joined(separator: "\n")
    }
}

private struct TransferOptionsView: View {
    let person: Participant
    let bill: Bill
    let methods: [PaymentMethod]
    @State private var copied = false
    @Environment(\.dismiss) private var dismiss

    private var amountMinor: Int { BillCalculator.summary(for: bill).amounts[person.id, default: 0] }
    private var offered: [PaymentMethod] { methods }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("\(person.name): \(Money.display(amountMinor, currency: bill.currencyCode))")
                        .font(.title2.bold())
                    Text("Выберите, куда удобнее перевести. При другой валюте сумма рассчитана по курсу, указанному в чеке.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ForEach(offered) { method in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(method.displayTitle).font(.headline)
                            Text("\(method.kind.title) · \(method.country) · \(method.currencyCode)")
                                .font(.caption).foregroundStyle(.secondary)
                            if let amount = amount(for: method) {
                                Text(Money.display(amount, currency: method.currencyCode))
                                    .font(.title3.bold())
                                if method.currencyCode != bill.currencyCode,
                                   let rate = bill.conversionRates.first(where: { $0.targetCurrencyCode == method.currencyCode }) {
                                    Text("1 \(bill.currencyCode) = \(NSDecimalNumber(decimal: rate.targetPerReceiptUnit)) \(method.currencyCode)")
                                        .font(.caption).foregroundStyle(.secondary)
                                    Text(rate.sourceLabel)
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Text(method.details).textSelection(.enabled)
                                HStack {
                                    Button(copied ? "Скопировано" : "Скопировать сумму и реквизиты") {
                                        UIPasteboard.general.string = message(for: method, amount: amount)
                                        copied = true
                                    }
                                    .buttonStyle(.bordered)
                                    ShareLink(item: message(for: method, amount: amount)) {
                                        Label("Отправить", systemImage: "square.and.arrow.up")
                                    }
                                    .buttonStyle(.bordered)
                                }
                                if method.kind == .link, let url = URL(string: method.details),
                                   url.scheme?.lowercased() == "https" {
                                    Link("Открыть ссылку на перевод", destination: url)
                                }
                            } else {
                                Text("Курс \(bill.currencyCode) → \(method.currencyCode) ещё не указан. Добавьте его в параметрах чека.")
                                    .font(.subheadline).foregroundStyle(Brand.coral)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(16)
                        .background(.white, in: RoundedRectangle(cornerRadius: 18))
                    }
                }
                .padding(20)
            }
            .background(Brand.cream)
            .navigationTitle("Перевод")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
    }

    private func amount(for method: PaymentMethod) -> Int? {
        if method.currencyCode == bill.currencyCode { return amountMinor }
        guard let rate = bill.conversionRates.first(where: { $0.targetCurrencyCode == method.currencyCode }) else {
            return nil
        }
        return Money.converted(amountMinor, from: bill.currencyCode, to: method.currencyCode,
                               at: rate.targetPerReceiptUnit)
    }

    private func message(for method: PaymentMethod, amount: Int) -> String {
        var lines = ["\(bill.title) · \(person.name): \(Money.display(amount, currency: method.currencyCode))",
                     "\(method.displayTitle): \(method.details)"]
        if let rate = bill.conversionRates.first(where: { $0.targetCurrencyCode == method.currencyCode }) {
            lines.append("Курс: \(rate.sourceLabel)")
        }
        return lines.joined(separator: "\n")
    }
}

struct DistributionReviewEditor: View {
    @State private var draft: Bill
    private let original: Bill
    let onSave: (Bill) -> Void
    @State private var saveError: String?
    @State private var itemToConvert: UUID?

    init(bill: Bill, onSave: @escaping (Bill) -> Void) {
        _draft = State(initialValue: bill)
        original = bill
        self.onSave = onSave
    }

    private var issues: [AllocationIssue] { AllocationValidator.issues(for: draft) }
    private var summary: BillSummary { BillCalculator.summary(for: draft) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Выберите, кому досталось каждое блюдо, и проверьте доли. Для сохранения все позиции должны быть распределены точно.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)

                    if !issues.isEmpty {
                        Label("Проверьте позиции: \(issues.count)", systemImage: "exclamationmark.triangle.fill")
                            .font(.headline)
                            .foregroundStyle(Brand.coral)
                    }

                    ForEach(draft.items) { item in
                        itemCard(item)
                    }

                    VStack(alignment: .leading, spacing: 9) {
                        Text("Суммы после изменений")
                            .font(.headline)
                        ForEach(draft.participants) { person in
                            HStack {
                                Text(person.name)
                                Spacer()
                                Text(Money.display(summary.amounts[person.id, default: 0], currency: draft.currencyCode))
                                    .bold()
                            }
                        }
                    }
                    .padding(16)
                    .background(.white, in: RoundedRectangle(cornerRadius: 20))
                }
                .padding(20)
                .padding(.bottom, 20)
            }
            .background(Brand.cream)
            .navigationTitle("Распределение")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Сбросить правки") { draft = original }
                }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    if let reason = AllocationValidator.saveBlockReason(for: draft) {
                        saveError = reason
                    } else {
                        onSave(draft)
                    }
                } label: {
                    Text("Сохранить распределение")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.violet)
                .padding(.horizontal, 20)
                .padding(.vertical, 10)
                .background(.regularMaterial)
            }
            .alert("Не удалось сохранить", isPresented: Binding(
                get: { saveError != nil },
                set: { if !$0 { saveError = nil } }
            )) {
                Button("Понятно", role: .cancel) { saveError = nil }
            } message: {
                Text(saveError ?? "Проверьте подсвеченные позиции.")
            }
            .confirmationDialog("Изменить способ деления?", isPresented: Binding(
                get: { itemToConvert != nil },
                set: { if !$0 { itemToConvert = nil } }
            ), titleVisibility: .visible) {
                if let selectedItemID = itemToConvert {
                    Button("Сменить способ и распределить заново", role: .destructive) {
                        guard let index = draft.items.firstIndex(where: { $0.id == selectedItemID }) else {
                            itemToConvert = nil
                            return
                        }
                        let newMode: SplitMode = draft.items[index].splitMode == .units ? .equal : .units
                        draft.items[index].resetAllocationsAndChangeSplitMode(to: newMode)
                        itemToConvert = nil
                    }
                }
                Button("Отмена", role: .cancel) { itemToConvert = nil }
            } message: {
                Text("Назначения только этой позиции будут очищены в черновике. Для сохранения распределите её заново.")
            }
        }
        .interactiveDismissDisabled(true)
    }

    private func itemCard(_ item: LineItem) -> some View {
        let issue = issues.first { $0.itemID == item.id }
        let assigned = item.splitMode == .equal ? item.allocatedShares : item.allocatedUnits
        let target = item.splitMode == .equal ? item.totalShares : item.quantity

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Text(item.name)
                    .font(.headline)
                    .foregroundStyle(Brand.ink)
                Spacer(minLength: 8)
                Text(Money.display(item.totalMinor, currency: draft.currencyCode))
                    .font(.subheadline.bold())
            }

            Text(item.splitMode == .equal ? "Доли: \(assigned) из \(target)" :
                 (assigned == 0 ? "Блюдо не распределено" : "Блюдо распределено"))
                .font(.subheadline.bold())
                .foregroundStyle(issue == nil ? Brand.ink : Brand.coral)

            Button(item.splitMode == .equal ? "Перейти к порциям" : "Разделить на доли") {
                itemToConvert = item.id
            }
            .font(.subheadline.bold())
            .foregroundStyle(Brand.violet)

            if let issue {
                Label(issue.message, systemImage: "exclamationmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Brand.coral)
            }

            if item.splitMode == .equal {
                HStack {
                    Text("Всего равных долей")
                        .font(.subheadline)
                    Spacer()
                    Button { changeShareCount(item.id, by: -1) } label: {
                        Image(systemName: "minus.circle.fill").font(.title2)
                    }
                    .disabled(item.totalShares <= max(1, item.allocatedShares))
                    Text("\(item.totalShares)")
                        .font(.headline.monospacedDigit())
                        .frame(minWidth: 24)
                    Button { changeShareCount(item.id, by: 1) } label: {
                        Image(systemName: "plus.circle.fill").font(.title2)
                    }
                    .disabled(item.totalShares >= 99)
                }
                .foregroundStyle(Brand.violet)
            }

            if item.splitMode == .units && item.quantity == 1 {
                ForEach(draft.participants) { person in
                    Button {
                        setOwner(person.id, for: item.id)
                    } label: {
                        HStack {
                            Text(person.name)
                            Spacer()
                            if item.unitShares.contains(where: { $0.participantID == person.id && $0.count > 0 }) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundStyle(Brand.violet)
                            } else {
                                Image(systemName: "circle")
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .frame(minHeight: 38)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Назначить: \(item.name), \(person.name)")
                }
            } else {
                ForEach(draft.participants) { person in
                    participantControl(for: person, item: item)
                }
            }

            if hasUneditableAllocations(item) {
                Button("Убрать некорректные назначения") {
                    cleanAllocations(item.id)
                }
                .font(.caption.bold())
            }
        }
        .padding(16)
        .background(issue == nil ? Color.white : Brand.coral.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .stroke(issue == nil ? Color.clear : Brand.coral, lineWidth: 2)
        }
    }

    private func participantControl(for person: Participant, item: LineItem) -> some View {
        let count = item.splitMode == .equal ? item.shares(for: person.id) :
            (item.unitShares.first(where: { $0.participantID == person.id })?.count ?? 0)
        return HStack(spacing: 12) {
            Text(person.name)
                .font(.subheadline)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button { changeAllocation(item.id, participantID: person.id, by: -1) } label: {
                Image(systemName: "minus")
                    .frame(width: 38, height: 38)
                    .background(Brand.cream, in: RoundedRectangle(cornerRadius: 10))
            }
            .disabled(count == 0)
            .accessibilityLabel("Уменьшить: \(item.name), \(person.name)")
            Text("\(count)")
                .font(.headline.monospacedDigit())
                .frame(minWidth: 22)
            Button { changeAllocation(item.id, participantID: person.id, by: 1) } label: {
                Image(systemName: "plus")
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Brand.violet, in: RoundedRectangle(cornerRadius: 10))
            }
            .disabled(item.remainingUnits == 0)
            .accessibilityLabel("Увеличить: \(item.name), \(person.name)")
        }
        .foregroundStyle(Brand.ink)
    }

    private func changeAllocation(_ itemID: UUID, participantID: UUID, by delta: Int) {
        guard let index = draft.items.firstIndex(where: { $0.id == itemID }) else { return }
        draft.items[index].changeAllocation(for: participantID, by: delta)
    }

    private func setOwner(_ participantID: UUID, for itemID: UUID) {
        guard let index = draft.items.firstIndex(where: { $0.id == itemID }),
              draft.items[index].splitMode == .units,
              draft.items[index].quantity == 1 else { return }
        draft.items[index].unitShares = [ParticipantUnits(participantID: participantID, count: 1)]
    }

    private func changeShareCount(_ itemID: UUID, by delta: Int) {
        guard let index = draft.items.firstIndex(where: { $0.id == itemID }) else { return }
        let count = draft.items[index].totalShares + delta
        guard (1...99).contains(count) else { return }
        draft.items[index].configureShares(count)
    }

    private func hasUneditableAllocations(_ item: LineItem) -> Bool {
        let ids = Set(draft.participants.map(\.id))
        return item.equalParticipantIDs.contains { !ids.contains($0) } ||
            item.unitShares.contains { !ids.contains($0.participantID) || $0.count <= 0 }
    }

    private func cleanAllocations(_ itemID: UUID) {
        guard let index = draft.items.firstIndex(where: { $0.id == itemID }) else { return }
        let ids = Set(draft.participants.map(\.id))
        draft.items[index].equalParticipantIDs.removeAll { !ids.contains($0) }
        draft.items[index].unitShares.removeAll { !ids.contains($0.participantID) || $0.count <= 0 }
    }
}
