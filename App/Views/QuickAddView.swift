import SwiftUI
import SwiftData
import ExpenseCore

/// Fast entry sheet: amount focused, account preset, recent merchants one tap away.
struct QuickAddView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    var preferredKind: AccountKind = .cash

    @State private var amountText = ""
    @State private var merchant = ""
    @State private var category: String?
    @State private var accountID: UUID?
    @State private var date = Date()
    @State private var isIncome = false
    @State private var notes = ""
    @State private var recent: [String] = []
    @FocusState private var amountFocused: Bool

    private var amount: Decimal? { Money.parse(amountText) }
    private var suggested: String {
        guard !merchant.isEmpty else { return DefaultCategories.uncategorized }
        return Store.categorize(merchant, amount: isIncome ? 1 : -1, kind: isIncome ? .income : .expense, ctx: ctx).category
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("₪").font(.system(size: 34, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                        TextField("0", text: $amountText)
                            .font(.system(size: 44, weight: .bold, design: .rounded))
                            .keyboardType(.decimalPad)
                            .focused($amountFocused)
                    }
                    Picker("Type", selection: $isIncome) {
                        Text("Expense").tag(false)
                        Text("Income").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                Section("Merchant") {
                    TextField("Where?", text: $merchant)
                        .textInputAutocapitalization(.words)
                    if !recent.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack {
                                ForEach(recent, id: \.self) { m in
                                    Button(m) { merchant = m }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    }
                }
                Section {
                    Picker("Account", selection: $accountID) {
                        ForEach(accounts.filter { !$0.isClosed && $0.kind.isSpendingAccount }) { a in
                            Label(a.name, systemImage: a.kind.symbol).tag(UUID?.some(a.id))
                        }
                    }
                    Picker("Category", selection: $category) {
                        Text("Auto (\(suggested))").tag(String?.none)
                        ForEach(categories) { c in Text(c.name).tag(String?.some(c.name)) }
                    }
                    DatePicker("Date", selection: $date, displayedComponents: [.date])
                    TextField("Notes (optional)", text: $notes)
                } footer: {
                    Text("Card purchases logged here are matched to the statement line when you import it later — no duplicates.")
                }
            }
            .screenBackground()
            .navigationTitle("Add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).bold().disabled(amount == nil)
                }
            }
            .onAppear {
                recent = Store.recentMerchants(ctx: ctx)
                let open = accounts.filter { !$0.isClosed }
                let match: Account? = {
                    switch preferredKind {
                    case .creditCard, .debitCard: return open.first { $0.kind == .creditCard } ?? open.first { $0.kind == .debitCard }
                    default: return open.first { $0.kind == preferredKind }
                    }
                }()
                accountID = (match ?? open.first { $0.kind == .cash } ?? open.first)?.id
                amountFocused = true
            }
        }
        .presentationDetents([.large])
    }

    private func save() {
        guard let amount else { return }
        let account = accounts.first { $0.id == accountID }
        Store.logExpense(amount: amount, merchant: merchant.isEmpty ? (isIncome ? "Income" : "Cash expense") : merchant,
                         category: category, account: account, date: date, kind: isIncome ? .income : .expense,
                         notes: notes.isEmpty ? nil : notes, source: .manual, ctx: ctx)
        dismiss()
    }
}
