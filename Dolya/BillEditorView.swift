import SwiftUI
import PhotosUI
import UIKit

struct BillEditorView: View {
    @Binding var bill: Bill
    @Binding var paymentMethods: [PaymentMethod]
    @State private var activeParticipantID: UUID?
    @State private var participantToEdit: Participant?
    @State private var lineToEdit: LineItem?
    @State private var showAllocationEditor = false
    @State private var openDistributionAfterLineEdit = false
    @State private var shareSetupItem: LineItem?
    @State private var adjustmentToEdit: Adjustment?
    @State private var showBillSettings = false
    @State private var showCurrencyPicker = false
    @State private var pendingCurrency: String?
    @State private var currencyError: String?
    @State private var showResults = false
    @State private var showCamera = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var pendingScan: ScannedReceipt?
    @State private var pendingPhotoData: Data?
    @State private var receiptImage: UIImage?
    @State private var showReceiptImage = false
    @State private var showReplacePrompt = false
    @State private var isScanning = false
    @State private var scanError: String?
    @State private var previousBill: Bill?
    @State private var deletedSnapshot: Bill?
    @State private var deletedMessage: String?
    @AppStorage("ocrLanguage") private var ocrLanguage = OCRLanguage.automatic.rawValue
    @AppStorage("recognitionEngine") private var recognitionEngine = RecognitionEngine.defaultValue.rawValue

    private var summary: BillSummary { BillCalculator.summary(for: bill) }
    private var allocationIsComplete: Bool { AllocationValidator.saveBlockReason(for: bill) == nil }
    private var activeIndex: Int? { bill.participants.firstIndex { $0.id == activeParticipantID } }
    private var isLastParticipant: Bool { activeIndex == bill.participants.count - 1 && !bill.participants.isEmpty }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                totalCard
                scanCard
                participantsSection
                itemsSection
                adjustmentsSection
                nextStepCard
            }
            .padding(20)
            .padding(.bottom, 36)
        }
        .background(Brand.cream)
        .navigationTitle(bill.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showBillSettings = true } label: { Image(systemName: "slider.horizontal.3") }
                    .accessibilityLabel("Параметры чека")
            }
        }
        .onAppear {
            if activeParticipantID == nil { activeParticipantID = bill.participants.first?.id }
            if allocationIsComplete { bill.distributionLocked = true }
            receiptImage = ReceiptPhotoStore.load(for: bill.id)
        }
        .onChange(of: allocationIsComplete) { _, isComplete in
            if isComplete { bill.distributionLocked = true }
        }
        .onChange(of: selectedPhoto) { _, photo in
            guard let photo else { return }
            Task {
                do {
                    guard let data = try await photo.loadTransferable(type: Data.self) else {
                        scanError = "Не удалось открыть фотографию."
                        return
                    }
                    await scan(data)
                } catch { scanError = error.localizedDescription }
            }
        }
        .sheet(item: $participantToEdit) { draft in
            ParticipantEditor(participant: draft, onSave: saveParticipant)
        }
        .sheet(item: $lineToEdit, onDismiss: {
            if openDistributionAfterLineEdit {
                openDistributionAfterLineEdit = false
                showAllocationEditor = true
            }
        }) { draft in
            LineEditor(item: draft, participants: bill.participants, currencyCode: bill.currencyCode,
                       distributionLocked: bill.distributionLocked,
                       onEditDistribution: { openDistributionAfterLineEdit = true }, onSave: saveLine)
        }
        .sheet(isPresented: $showAllocationEditor) {
            DistributionReviewEditor(bill: bill) { updated in
                var normalized = updated
                normalized.expandSeparateInstances()
                bill = normalized
                showAllocationEditor = false
            }
        }
        .sheet(item: $shareSetupItem) { draft in
            ShareSetupEditor(item: draft) { count in configureShares(for: draft.id, count: count) }
        }
        .sheet(item: $adjustmentToEdit) { draft in
            AdjustmentEditor(adjustment: draft, currencyCode: bill.currencyCode, onSave: saveAdjustment)
        }
        .sheet(isPresented: $showBillSettings) {
            BillSettingsEditor(bill: bill, paymentMethods: $paymentMethods) { updated in
                bill = updated
                UserDefaults.standard.set(updated.currencyCode, forKey: "preferredCurrencyCode")
            }
        }
        .sheet(isPresented: $showCurrencyPicker) {
            CurrencyPickerSheet(selectedCode: bill.currencyCode) { code in
                guard code != bill.currencyCode else { return }
                if bill.items.isEmpty && bill.adjustments.isEmpty {
                    changeCurrency(to: code)
                } else { pendingCurrency = code }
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
        .sheet(isPresented: $showResults) {
            ResultsView(bill: $bill, paymentMethods: $paymentMethods)
        }
        .sheet(isPresented: $showReceiptImage) {
            if let receiptImage { ReceiptPhotoReview(image: receiptImage) }
        }
        .sheet(isPresented: $showCamera) {
            CameraPicker { data in Task { await scan(data) } }
                .ignoresSafeArea()
        }
        .confirmationDialog("Заменить позиции чека?", isPresented: $showReplacePrompt) {
            Button("Заменить позиции", role: .destructive) { applyPendingScan() }
        } message: {
            Text("Текущее распределение блюд будет удалено.")
        }
        .alert("Не удалось прочитать чек", isPresented: Binding(
            get: { scanError != nil },
            set: { if !$0 { scanError = nil } }
        )) {
            Button("Понятно", role: .cancel) { scanError = nil }
        } message: {
            Text(scanError ?? "Проверьте фото или добавьте позиции вручную.")
        }
        .alert("Не удалось изменить валюту", isPresented: Binding(
            get: { currencyError != nil },
            set: { if !$0 { currencyError = nil } }
        )) {
            Button("Понятно", role: .cancel) { currencyError = nil }
        } message: {
            Text(currencyError ?? "Попробуйте другую валюту.")
        }
    }

    private var totalCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("СУММА ПОЗИЦИЙ")
                .font(.caption.bold())
                .tracking(1.4)
                .foregroundStyle(.white.opacity(0.75))
            Text(Money.display(bill.calculatedTotalMinor, currency: bill.currencyCode))
                .font(.system(size: 38, weight: .bold, design: .rounded))
                .minimumScaleFactor(0.7)
                .foregroundStyle(.white)
            Button { showCurrencyPicker = true } label: {
                HStack(spacing: 5) {
                    Text("Валюта чека: \(bill.currencyCode)")
                    Image(systemName: "chevron.down")
                }
                .font(.subheadline.bold())
                .foregroundStyle(.white)
            }
            .disabled(isScanning)
            HStack(spacing: 8) {
                Image(systemName: bill.receiptTotalMinor == nil ? "questionmark.circle.fill" :
                      summary.differenceMinor == 0 ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                Text(bill.receiptTotalMinor == nil ? "Итог чека ещё не указан" :
                     summary.differenceMinor == 0 ? "Сумма совпала — проверьте позиции" :
                     "Разница с чеком: \(Money.display(summary.differenceMinor, currency: bill.currencyCode))")
            }
            .font(.subheadline)
            .foregroundStyle(.white.opacity(0.9))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .background(Brand.violet.gradient, in: RoundedRectangle(cornerRadius: 26))
    }

    private var scanCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button { showCamera = true } label: {
                        Label("Снять чек", systemImage: "camera.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .disabled(isScanning)
                }
                PhotosPicker(selection: $selectedPhoto, matching: .images) {
                    Label("Выбрать фото", systemImage: "photo.on.rectangle")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(isScanning)
            }
            Button("Распознавание: \((RecognitionEngine(rawValue: recognitionEngine) ?? .appleVision).title)") {
                showBillSettings = true
            }
            .font(.caption)
            if (RecognitionEngine(rawValue: recognitionEngine) ?? .appleVision) == .openAISol,
               !OpenAIKeyStore.hasKey {
                Button("Добавить ключ OpenAI") { showBillSettings = true }
                    .font(.caption.bold())
            }
            if let receiptImage {
                Button { showReceiptImage = true } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(uiImage: receiptImage)
                            .resizable().scaledToFill()
                            .frame(width: 62, height: 78).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Сверить по фото").font(.subheadline.bold())
                            Text("Откройте оригинал и проверьте названия и суммы")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                    }
                    .padding(10)
                    .background(.white, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
            }
            ForEach(bill.scanNotes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(Brand.ink)
            }
        }
        .font(.subheadline.bold())
        .overlay {
            if isScanning {
                ProgressView("Читаем чек…")
                    .padding(12)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }

    private var participantsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("Участники", subtitle: bill.distributionLocked ? "Распределение завершено" : "Выберите, чей сейчас ход")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    ForEach(bill.participants) { participant in
                        if bill.distributionLocked {
                            Text(participant.name)
                                .font(.subheadline.bold())
                                .foregroundStyle(Brand.ink)
                                .padding(.horizontal, 15)
                                .padding(.vertical, 11)
                                .background(.white, in: Capsule())
                        } else {
                            Button { activeParticipantID = participant.id } label: {
                                HStack(spacing: 7) {
                                    if activeParticipantID == participant.id { Image(systemName: "checkmark.circle.fill") }
                                    Text(participant.name)
                                }
                                .font(.subheadline.bold())
                                .foregroundStyle(activeParticipantID == participant.id ? .white : Brand.ink)
                                .padding(.horizontal, 15)
                                .padding(.vertical, 11)
                                .background(activeParticipantID == participant.id ? Brand.ink : .white,
                                            in: Capsule())
                            }
                            .contextMenu {
                                Button("Переименовать") { participantToEdit = participant }
                                Button("Удалить", role: .destructive) { deleteParticipant(participant.id) }
                            }
                        }
                    }
                    if !bill.distributionLocked {
                        Button { participantToEdit = Participant(name: "") } label: {
                            Label("Добавить", systemImage: "plus")
                                .font(.subheadline.bold())
                                .padding(.horizontal, 15)
                                .padding(.vertical, 11)
                                .background(.white, in: Capsule())
                        }
                    }
                }
            }
            if !bill.distributionLocked {
                Text("Удерживайте имя, чтобы переименовать или удалить участника.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !bill.items.isEmpty && !bill.participants.isEmpty {
                Button { showAllocationEditor = true } label: {
                    Label("Изменить распределение", systemImage: "person.2.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.violet)
                Text("Здесь можно изменить порции, доли и способ деления уже распределённых блюд.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var itemsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("Позиции", subtitle: bill.distributionLocked
                           ? "Каждая карточка — одно блюдо. Исправьте позицию или измените доли выше"
                           : "Каждая карточка — одно блюдо. Свободное можно забрать или разделить")
            if bill.items.isEmpty {
                ContentUnavailableView("Пока нет позиций", systemImage: "fork.knife",
                    description: Text("Снимите чек или добавьте блюдо вручную."))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(.white, in: RoundedRectangle(cornerRadius: 20))
            }
            ForEach(bill.items) { item in
                VStack(alignment: .leading, spacing: 0) {
                    Button { lineToEdit = item } label: {
                        HStack(alignment: .top, spacing: 12) {
                            RoundedRectangle(cornerRadius: 5)
                                .fill(item.remainingUnits == 0 ? Brand.mint : Brand.coral.opacity(0.28))
                                .frame(width: 7)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(item.name).font(.headline).foregroundStyle(Brand.ink)
                                Text(itemDetail(item))
                                    .font(.caption)
                                    .foregroundStyle(item.remainingUnits == 0 ? .secondary : Brand.coral)
                            }
                            Spacer(minLength: 4)
                            VStack(alignment: .trailing, spacing: 5) {
                                Text(Money.display(item.totalMinor, currency: bill.currencyCode))
                                    .font(.subheadline.bold()).foregroundStyle(Brand.ink)
                                if item.quantity > 1 {
                                    Text("Старая строка · × \(item.quantity)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .padding(15)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain)
                    VStack(spacing: 10) {
                        HStack {
                            Button { lineToEdit = item } label: {
                                Label("Исправить позицию", systemImage: "pencil")
                                    .font(.subheadline.bold())
                                    .frame(minHeight: 38)
                            }
                            .accessibilityLabel("Исправить: \(item.name)")
                            Spacer()
                            if bill.distributionLocked {
                                EmptyView()
                            } else if item.splitMode == .units && item.allocatedUnits > 0 {
                                Text("По порциям · способ меняется в итогах")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                Button { shareSetupItem = item } label: {
                                    Text(item.splitMode == .equal ?
                                         "Долей: \(item.totalShares) · изменить" : "Разделить на доли")
                                        .font(.subheadline.bold())
                                        .frame(minHeight: 38)
                                }
                                .accessibilityLabel("Настроить доли: \(item.name)")
                            }
                        }
                        .foregroundStyle(Brand.violet)
                        if !bill.distributionLocked, let activeParticipantID {
                            allocationControls(for: item, participantID: activeParticipantID)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 14)
                }
                .background(.white, in: RoundedRectangle(cornerRadius: 18))
                .contextMenu {
                    if item.quantity == 1 {
                        Button("Добавить такое же блюдо") { addCopy(of: item) }
                    }
                    Button("Удалить позицию", role: .destructive) {
                        rememberDeletion("Позиция «\(item.name)» удалена")
                        bill.items.removeAll { $0.id == item.id }
                    }
                }
            }
            Button { lineToEdit = LineItem(name: "", totalMinor: 0) } label: {
                Label("Добавить позицию", systemImage: "plus.circle.fill")
                    .font(.subheadline.bold())
            }
            .padding(.top, 3)
        }
    }

    private var adjustmentsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("Скидка и сборы", subtitle: "Распределяются пропорционально стоимости блюд")
            ForEach(bill.adjustments) { adjustment in
                Button { adjustmentToEdit = adjustment } label: {
                    HStack {
                        Text(adjustment.title)
                        Spacer()
                        Text(Money.display(adjustment.amountMinor, currency: bill.currencyCode))
                    }
                    .padding(14)
                    .background(.white, in: RoundedRectangle(cornerRadius: 16))
                }
                .contextMenu {
                    Button("Удалить", role: .destructive) {
                        rememberDeletion("«\(adjustment.title)» удалено")
                        bill.adjustments.removeAll { $0.id == adjustment.id }
                    }
                }
            }
            Button { adjustmentToEdit = Adjustment(title: "", amountMinor: 0) } label: {
                Label("Добавить скидку или сбор", systemImage: "plus.circle.fill")
                    .font(.subheadline.bold())
            }
        }
    }

    private var nextStepCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let deletedMessage, deletedSnapshot != nil {
                HStack {
                    Text(deletedMessage).font(.subheadline)
                    Spacer()
                    Button("Отменить") {
                        if let deletedSnapshot { bill = deletedSnapshot }
                        self.deletedSnapshot = nil
                        self.deletedMessage = nil
                    }
                    .font(.subheadline.bold())
                }
            }
            if summary.unassignedUnits > 0 {
                Label("Осталось распределить: \(summary.unassignedUnits)", systemImage: "circle.dotted")
                    .font(.headline)
                    .foregroundStyle(Brand.coral)
            } else if !bill.items.isEmpty {
                Label("Все позиции распределены", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
            }
            if !bill.distributionLocked, let index = activeIndex, index < bill.participants.count - 1 {
                Button {
                    activeParticipantID = bill.participants[index + 1].id
                } label: {
                    Label("Передать: \(bill.participants[index + 1].name)", systemImage: "arrow.right")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.violet)
            }
            if !bill.distributionLocked && isLastParticipant && summary.unassignedUnits > 0, let id = activeParticipantID {
                Button {
                    previousBill = bill
                    bill.assignRemaining(to: id)
                } label: {
                    Label("Забрать всё оставшееся", systemImage: "tray.full.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
                .tint(Brand.coral)
            }
            if !bill.distributionLocked && previousBill != nil {
                Button("Отменить распределение") {
                    if let previousBill { bill = previousBill }
                    previousBill = nil
                }
                .font(.subheadline)
            }
            Button { showResults = true } label: {
                Label("Посмотреть итоги", systemImage: "chart.pie.fill")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
            }
            .buttonStyle(.bordered)
        }
        .padding(18)
        .background(.white, in: RoundedRectangle(cornerRadius: 22))
    }

    private func sectionHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.title2.bold()).foregroundStyle(Brand.ink)
            Text(subtitle).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func allocationControls(for item: LineItem, participantID: UUID) -> some View {
        if item.splitMode == .units && item.quantity == 1 {
            let owner = item.unitShares.first(where: { $0.count > 0 })?.participantID
            return AnyView(Group {
                if owner == nil {
                    Button { changeAllocation(item.id, by: 1) } label: {
                        Label("Забрать блюдо", systemImage: "hand.raised.fill")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.violet)
                    .accessibilityLabel("Забрать блюдо: \(item.name)")
                } else if owner == participantID {
                    Button { changeAllocation(item.id, by: -1) } label: {
                        Label("Вернуть блюдо", systemImage: "arrow.uturn.backward")
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("Вернуть блюдо: \(item.name)")
                } else {
                    Text("Это блюдо уже взял другой участник")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            })
        }
        let isShares = item.splitMode == .equal
        let ownCount = isShares ? item.shares(for: participantID) :
            (item.unitShares.first(where: { $0.participantID == participantID })?.count ?? 0)
        return AnyView(HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(isShares ? "Мои доли" : "Мои порции")
                    .font(.subheadline.bold())
                Text(isShares ? "из \(item.totalShares) долей" : "из \(item.quantity) шт.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button { changeAllocation(item.id, by: -1) } label: {
                Image(systemName: "minus")
                    .font(.headline)
                    .frame(width: 42, height: 42)
                    .background(Brand.cream, in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(ownCount == 0)
            .opacity(ownCount == 0 ? 0.35 : 1)
            .accessibilityLabel("Вернуть \(isShares ? "долю" : "порцию"): \(item.name)")
            Text("\(ownCount)")
                .font(.title3.bold().monospacedDigit())
                .frame(minWidth: 24)
                .accessibilityLabel("Мои \(isShares ? "доли" : "порции"): \(ownCount)")
            Button { changeAllocation(item.id, by: 1) } label: {
                Image(systemName: "plus")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 42, height: 42)
                    .background(Brand.violet, in: RoundedRectangle(cornerRadius: 12))
            }
            .disabled(item.remainingUnits == 0)
            .opacity(item.remainingUnits == 0 ? 0.35 : 1)
            .accessibilityLabel("Взять \(isShares ? "долю" : "порцию"): \(item.name)")
        }
        .foregroundStyle(Brand.ink)
        .padding(10)
        .background(Brand.cream.opacity(0.6), in: RoundedRectangle(cornerRadius: 16)))
    }

    private func itemDetail(_ item: LineItem) -> String {
        if item.splitMode == .equal {
            let taken = item.allocatedShares
            let names = bill.participants.compactMap { person -> String? in
                let count = item.shares(for: person.id)
                return count > 0 ? "\(person.name) × \(count)" : nil
            }
            let progress = "Взято \(taken) из \(item.totalShares) долей"
            return names.isEmpty ? progress : progress + " · " + names.joined(separator: ", ")
        }
        let assigned = item.unitShares.compactMap { share -> String? in
            guard let name = bill.participants.first(where: { $0.id == share.participantID })?.name,
                  share.count > 0 else { return nil }
            return item.quantity == 1 ? name : "\(name) × \(share.count)"
        }
        return assigned.isEmpty ? "Свободно" : assigned.joined(separator: ", ") +
            (item.remainingUnits > 0 ? " · осталось \(item.remainingUnits)" : "")
    }

    private func saveParticipant(_ participant: Participant) {
        if let index = bill.participants.firstIndex(where: { $0.id == participant.id }) {
            bill.participants[index] = participant
        } else {
            bill.participants.append(participant)
            if activeParticipantID == nil { activeParticipantID = participant.id }
        }
        participantToEdit = nil
    }

    private func deleteParticipant(_ id: UUID) {
        if let person = bill.participants.first(where: { $0.id == id }) {
            rememberDeletion("Участник «\(person.name)» удалён")
        }
        bill.participants.removeAll { $0.id == id }
        for index in bill.items.indices {
            bill.items[index].unitShares.removeAll { $0.participantID == id }
            bill.items[index].equalParticipantIDs.removeAll { $0 == id }
        }
        if bill.payerID == id { bill.payerID = nil }
        if activeParticipantID == id { activeParticipantID = bill.participants.first?.id }
    }

    private func rememberDeletion(_ message: String) {
        deletedSnapshot = bill
        deletedMessage = message
    }

    private func saveLine(_ item: LineItem) {
        previousBill = nil
        if let index = bill.items.firstIndex(where: { $0.id == item.id }) {
            bill.items[index] = item
        } else { bill.items.append(item) }
        bill.expandSeparateInstances()
        lineToEdit = nil
    }

    private func addCopy(of item: LineItem) {
        guard let index = bill.items.firstIndex(where: { $0.id == item.id }) else { return }
        var copy = item
        copy.id = UUID()
        copy.quantity = 1
        copy.splitMode = .units
        copy.unitShares = []
        copy.equalParticipantIDs = []
        copy.shareCount = nil
        bill.items.insert(copy, at: index + 1)
    }

    private func configureShares(for itemID: UUID, count: Int) {
        guard !bill.distributionLocked,
              let index = bill.items.firstIndex(where: { $0.id == itemID }),
              bill.items[index].configureShares(count) else { return }
        previousBill = nil
        shareSetupItem = nil
    }

    private func changeAllocation(_ itemID: UUID, by delta: Int) {
        guard !bill.distributionLocked,
              let personID = activeParticipantID,
              let index = bill.items.firstIndex(where: { $0.id == itemID }),
              bill.items[index].changeAllocation(for: personID, by: delta) else { return }
        previousBill = nil
    }

    private func saveAdjustment(_ adjustment: Adjustment) {
        if let index = bill.adjustments.firstIndex(where: { $0.id == adjustment.id }) {
            bill.adjustments[index] = adjustment
        } else { bill.adjustments.append(adjustment) }
        adjustmentToEdit = nil
    }

    private func changeCurrency(to code: String) {
        do {
            try bill.changeCurrencyLabel(to: code)
            UserDefaults.standard.set(bill.currencyCode, forKey: "preferredCurrencyCode")
            currencyError = nil
        } catch { currencyError = error.localizedDescription }
    }

    @MainActor
    private func scan(_ data: Data) async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false; selectedPhoto = nil }
        do {
            let engine = RecognitionEngine(rawValue: recognitionEngine) ?? .appleVision
            let result: ScannedReceipt
            if engine == .openAISol {
                result = try await OpenAIReceiptScanner.scan(imageData: data, assumedCurrency: bill.currencyCode)
            } else {
                let language = OCRLanguage(rawValue: ocrLanguage) ?? .automatic
                result = try await Task.detached(priority: .userInitiated) {
                    try ReceiptScanner.scan(imageData: data, language: language)
                }.value
            }
            guard !result.items.isEmpty else {
                scanError = "На фото не удалось найти позиции с ценами. Добавьте их вручную или попробуйте другой снимок."
                return
            }
            pendingScan = result
            pendingPhotoData = data
            if bill.items.isEmpty { applyPendingScan() }
            else { showReplacePrompt = true }
        } catch { scanError = error.localizedDescription }
    }

    private func applyPendingScan() {
        guard let result = pendingScan else { return }
        bill.items = result.items
        bill.expandSeparateInstances()
        bill.adjustments = result.adjustments
        bill.receiptTotalMinor = result.totalMinor
        bill.scanNotes = result.assessment?.reasons ?? []
        if !bill.currencyWasChosenManually,
           let recognized = CurrencyCatalog.normalized(result.currencyCode) {
            bill.currencyCode = recognized
        }
        if let pendingPhotoData {
            do {
                try ReceiptPhotoStore.save(pendingPhotoData, for: bill.id)
                receiptImage = ReceiptPhotoStore.load(for: bill.id)
            } catch {
                bill.scanNotes.append("Фото не сохранилось на устройстве: \(error.localizedDescription)")
            }
        }
        pendingScan = nil
        pendingPhotoData = nil
    }
}

private struct ReceiptPhotoReview: View {
    let image: UIImage
    @State private var scale: CGFloat = 1
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView([.horizontal, .vertical]) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: UIScreen.main.bounds.width * scale)
                    .gesture(MagnifyGesture().onChanged { scale = min(4, max(1, $0.magnification)) })
                    .frame(maxWidth: .infinity)
            }
            .background(Brand.cream)
            .navigationTitle("Фото чека")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } } }
        }
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var onCapture: (Data) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(parent: CameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController,
                                   didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage,
               let data = image.jpegData(compressionQuality: 0.85) {
                parent.onCapture(data)
            }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
