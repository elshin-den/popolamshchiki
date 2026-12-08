import SwiftUI

@main
struct DolyaApp: App {
    var body: some Scene {
        WindowGroup {
            HomeView()
                .tint(Brand.ink)
        }
    }
}

enum Brand {
    static let ink = Color(red: 0.16, green: 0.16, blue: 0.28)
    static let violet = Color(red: 0.42, green: 0.35, blue: 0.86)
    static let coral = Color(red: 1.00, green: 0.43, blue: 0.40)
    static let cream = Color(red: 0.98, green: 0.97, blue: 0.95)
    static let mint = Color(red: 0.82, green: 0.94, blue: 0.87)
}

enum BillStorage {
    private static var url: URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appendingPathComponent("bills.json")
    }

    static func load() -> [Bill] {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("--uitest-reset") { return [] }
        #endif
        guard let data = try? Data(contentsOf: url),
              let bills = try? JSONDecoder().decode([Bill].self, from: data) else { return [] }
        var expanded = bills
        let changed = expanded.indices.reduce(false) { migrated, index in
            expanded[index].expandSeparateInstances() || migrated
        }
        if changed {
            let backup = url.deletingLastPathComponent().appendingPathComponent("bills-before-instances.json")
            if !FileManager.default.fileExists(atPath: backup.path) {
                try? data.write(to: backup, options: .atomic)
            }
            save(expanded)
        }
        return expanded
    }

    static func save(_ bills: [Bill]) {
        guard let data = try? JSONEncoder().encode(bills) else { return }
        try? data.write(to: url, options: .atomic)
    }
}

struct HomeView: View {
    @State private var bills = BillStorage.load()
    @State private var paymentMethods = PaymentMethodStore.load()
    @State private var path: [UUID] = []
    @State private var showNewBillSheet = false
    @State private var showPaymentMethods = false
    @State private var pendingNewBillID: UUID?
    @State private var billToRename: Bill?
    @State private var billToDelete: Bill?
    @State private var deletedBill: (bill: Bill, index: Int)?

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 12) {
                        Image(systemName: "receipt.fill")
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 56, height: 56)
                            .background(Brand.coral, in: RoundedRectangle(cornerRadius: 18))
                        Text("Поели — поделили")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                            .foregroundStyle(Brand.ink)
                        Text("Снимите чек, передайте телефон друзьям и разделите счёт за пару минут.")
                            .font(.body)
                            .foregroundStyle(.secondary)
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Brand.mint, in: RoundedRectangle(cornerRadius: 28))

                    Button {
                        showNewBillSheet = true
                    } label: {
                        Label("Новый чек", systemImage: "plus")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 17)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Brand.violet)

                    Button { showPaymentMethods = true } label: {
                        Label("Мои способы перевода", systemImage: "creditcard")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)

                    if let deletedBill {
                        Button("Вернуть чек «\(deletedBill.bill.title)»") {
                            bills.insert(deletedBill.bill, at: min(deletedBill.index, bills.count))
                            self.deletedBill = nil
                        }
                        .font(.subheadline.bold())
                    }

                    if !bills.isEmpty {
                        Text("Недавние чеки")
                            .font(.title2.bold())
                            .foregroundStyle(Brand.ink)
                        ForEach(bills) { bill in
                            HStack(spacing: 0) {
                                NavigationLink(value: bill.id) {
                                    HStack(spacing: 14) {
                                        Image(systemName: "receipt")
                                            .font(.title3)
                                            .foregroundStyle(Brand.violet)
                                            .frame(width: 44, height: 44)
                                            .background(Brand.cream, in: RoundedRectangle(cornerRadius: 14))
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(bill.title)
                                                .font(.headline)
                                                .foregroundStyle(Brand.ink)
                                                .lineLimit(1)
                                            Text(bill.createdAt, style: .date)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                        Spacer(minLength: 4)
                                        Text(Money.display(bill.calculatedTotalMinor, currency: bill.currencyCode))
                                            .font(.subheadline.bold())
                                            .foregroundStyle(Brand.ink)
                                            .lineLimit(1)
                                            .minimumScaleFactor(0.75)
                                    }
                                    .padding(14)
                                }
                                .buttonStyle(.plain)
                                Menu {
                                    Button { billToRename = bill } label: {
                                        Label("Переименовать", systemImage: "pencil")
                                    }
                                    Button(role: .destructive) { billToDelete = bill } label: {
                                        Label("Удалить чек", systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.headline)
                                        .foregroundStyle(Brand.ink)
                                        .frame(width: 44, height: 44)
                                        .contentShape(Rectangle())
                                }
                                .accessibilityLabel("Действия с чеком: \(bill.title)")
                                .padding(.trailing, 8)
                            }
                            .background(.white, in: RoundedRectangle(cornerRadius: 20))
                        }
                    }
                }
                .padding(20)
            }
            .background(Brand.cream)
            .navigationTitle("Чеки")
            .navigationDestination(for: UUID.self) { id in
                if let index = bills.firstIndex(where: { $0.id == id }) {
                    BillEditorView(bill: $bills[index], paymentMethods: $paymentMethods)
                }
            }
            .sheet(isPresented: $showNewBillSheet, onDismiss: {
                if let id = pendingNewBillID {
                    pendingNewBillID = nil
                    path.append(id)
                }
            }) {
                NewBillSheet { title in
                    var newBill = Bill()
                    newBill.title = normalizedBillTitle(title)
                    newBill.currencyCode = UserDefaults.standard.string(forKey: "preferredCurrencyCode") ?? "KZT"
                    bills.insert(newBill, at: 0)
                    pendingNewBillID = newBill.id
                    showNewBillSheet = false
                }
            }
            .sheet(isPresented: $showPaymentMethods) {
                PaymentMethodsView(methods: paymentMethods) { updated in
                    try PaymentMethodStore.save(updated)
                    paymentMethods = updated
                }
            }
            .sheet(item: $billToRename) { bill in
                RenameBillSheet(initialTitle: bill.title) { title in
                    guard let index = bills.firstIndex(where: { $0.id == bill.id }) else { return }
                    bills[index].title = normalizedBillTitle(title)
                }
            }
            .confirmationDialog("Удалить чек?", isPresented: Binding(
                get: { billToDelete != nil },
                set: { if !$0 { billToDelete = nil } }
            ), titleVisibility: .visible) {
                Button("Удалить чек", role: .destructive) {
                    if let id = billToDelete?.id,
                       let index = bills.firstIndex(where: { $0.id == id }) {
                        if let old = deletedBill { ReceiptPhotoStore.delete(for: old.bill.id) }
                        deletedBill = (bills[index], index)
                        bills.remove(at: index)
                    }
                    billToDelete = nil
                }
                Button("Отмена", role: .cancel) { billToDelete = nil }
            } message: {
                Text("«\(billToDelete?.title ?? "Чек")» и все его позиции будут удалены с устройства.")
            }
            .onChange(of: bills) { _, updated in BillStorage.save(updated) }
            .onAppear {
                var retained = Set(bills.map(\.id))
                if let deletedBill { retained.insert(deletedBill.bill.id) }
                ReceiptPhotoStore.prune(keeping: retained)
            }
        }
    }
}

private func normalizedBillTitle(_ title: String) -> String {
    let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? "Новый чек" : name
}

private struct NewBillSheet: View {
    @State private var title = "Новый чек"
    let onContinue: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Название чека", text: $title)
                        .textInputAutocapitalization(.sentences)
                        .submitLabel(.done)
                } header: {
                    Text("Название")
                } footer: {
                    Text("Название можно оставить как есть или изменить позже.")
                }

                Button {
                    onContinue(title)
                } label: {
                    Text("Продолжить")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                }
            }
            .navigationTitle("Новый чек")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct RenameBillSheet: View {
    @State private var title: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    init(initialTitle: String, onSave: @escaping (String) -> Void) {
        _title = State(initialValue: initialTitle)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Название чека", text: $title)
                    .textInputAutocapitalization(.sentences)
                Text("Название необязательно. Пустое поле вернёт название «Новый чек».")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .navigationTitle("Название чека")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Отмена") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Сохранить") {
                        onSave(title)
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }
}
