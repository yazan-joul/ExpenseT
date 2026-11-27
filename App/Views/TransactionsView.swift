import SwiftUI
import SwiftData
import ExpenseCore

struct TransactionsView: View {
    @Environment(\.modelContext) private var ctx
    @EnvironmentObject private var router: AppRouter
    @Query(sort: \Txn.date, order: .reverse) private var txns: [Txn]
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @Query(sort: \Category.sortOrder) private var categories: [Category]

    @State private var search = ""
    @State private var accountFilter: UUID?
    @State private var categoryFilter: String?
    @State private var kindFilter: TxnKind?
    @State private var reviewOnly = false
    @State private var period = Period(preset: .all)
    @State private var recategorizing: Txn?

    private var filtered: [Txn] {
        let q = search.trimmingCharacters(in: .whitespaces).lowercased()
        let (start, end) = period.range(earliest: txns.last?.localDate)
        return txns.filter { t in
            if period.preset != .all {
                let d = t.localDate
                if d < start || d > end { return false }
            }
            if reviewOnly && !t.needsReview { return false }
            if let a = accountFilter, t.account?.id != a { return false }
            if let c = categoryFilter, t.categoryName != c { return false }
            if let k = kindFilter, t.kind != k { return false }
            if !q.isEmpty {
                let hay = (t.merchant + " " + t.rawDescription + " " + t.categoryName + " " + (t.notes ?? "")).lowercased()
                if !hay.contains(q) && !Money.format(t.amount).contains(q) { return false }
            }
            return true
        }
    }

    private var sections: [(day: Date, items: [Txn])] {
        let grouped = Dictionary(grouping: filtered) { Calendar.current.startOfDay(for: $0.date) }
        return grouped.keys.sorted(by: >).map { ($0, grouped[$0]!) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if txns.isEmpty {
                    EmptyStateView(title: "No transactions", message: "Import a statement from the More tab or add one with +.",
                                   symbol: "list.bullet.rectangle")
                } else {
                    list
                }
            }
            .navigationTitle("Transactions")
            .searchable(text: $search, prompt: "Merchant, category, amount")
            .screenBackground()
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { filterMenu }
                MainToolbar()
            }
            .sheet(item: $recategorizing) { t in
                CategoryPickerSheet(txn: t)
            }
        }
    }

    private var list: some View {
        List {
            Section {
                PeriodPicker(period: $period, presets: [.all, .thisMonth, .lastMonth, .last3, .thisYear, .custom])
                    .padding(.horizontal, -20)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                if hasFilter {
                    let spent = filtered.filter { $0.kind == .expense }.reduce(Decimal(0)) { $0 + $1.amount }
                    let received = filtered.filter { $0.kind == .income }.reduce(Decimal(0)) { $0 + $1.amount }
                    HStack(spacing: 10) {
                        StatPill(label: "\(filtered.count) items", value: period.preset == .all ? "All time" : period.label(earliest: txns.last?.localDate), symbol: "number")
                        StatPill(label: "Spent", value: Money.format(-spent.double))
                        StatPill(label: "Received", value: Money.format(received.double), color: .green)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    Button("Clear filters") { clearFilters() }
                }
            }
            ForEach(sections, id: \.day) { section in
                Section {
                    ForEach(section.items) { t in
                        NavigationLink { TransactionDetailView(txn: t) } label: { TxnRow(txn: t) }
                            .swipeActions(edge: .leading) {
                                Button { recategorizing = t } label: { Label("Category", systemImage: "tag") }.tint(.indigo)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { Store.deleteTxn(t, ctx: ctx) } label: { Label("Delete", systemImage: "trash") }
                            }
                    }
                } header: {
                    HStack {
                        Text(section.day, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated).year())
                        Spacer()
                        let daySpend = section.items.filter { $0.kind == .expense }.reduce(Decimal(0)) { $0 + $1.amount }
                        if daySpend != 0 { Text(Money.format(daySpend)).monospacedDigit() }
                    }
                }
                .listRowBackground(Rectangle().fill(.ultraThinMaterial))
            }
        }
        .listStyle(.insetGrouped)
    }

    private var hasFilter: Bool { accountFilter != nil || categoryFilter != nil || kindFilter != nil || reviewOnly || !search.isEmpty || period.preset != .all }

    private func clearFilters() {
        accountFilter = nil; categoryFilter = nil; kindFilter = nil; reviewOnly = false; search = ""; period.preset = .all
    }

    private var filterMenu: some View {
        Menu {
            Toggle("Needs review", isOn: $reviewOnly)
            Picker("Account", selection: $accountFilter) {
                Text("All accounts").tag(UUID?.none)
                ForEach(accounts) { a in Text(a.name).tag(UUID?.some(a.id)) }
            }
            Picker("Category", selection: $categoryFilter) {
                Text("All categories").tag(String?.none)
                ForEach(categories) { c in Text(c.name).tag(String?.some(c.name)) }
            }
            Picker("Type", selection: $kindFilter) {
                Text("All types").tag(TxnKind?.none)
                ForEach(TxnKind.allCases) { k in Text(k.displayName).tag(TxnKind?.some(k)) }
            }
            if hasFilter { Button("Clear filters", role: .destructive) { clearFilters() } }
        } label: {
            Image(systemName: hasFilter ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
        }
    }
}

// MARK: - Detail / edit

struct TransactionDetailView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.dismiss) private var dismiss
    @Bindable var txn: Txn
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @State private var picking = false
    @State private var amountText = ""

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    CategoryIcon(name: txn.categoryName, size: 48)
                    VStack(alignment: .leading) {
                        Text(txn.merchant).font(.title3.weight(.semibold))
                        Text(Money.format(txn.amount, signed: txn.amount > 0)).font(.title2.monospacedDigit())
                    }
                }
                .padding(.vertical, 4)
            }
            Section("Details") {
                Button { picking = true } label: {
                    LabeledContent("Category") { Text(txn.categoryName).foregroundStyle(.primary) }
                }
                Picker("Type", selection: Binding(get: { txn.kind }, set: { txn.kind = $0; save() })) {
                    ForEach(TxnKind.allCases) { Text($0.displayName).tag($0) }
                }
                Picker("Account", selection: Binding(get: { txn.account?.id }, set: { id in txn.account = accounts.first { $0.id == id }; save() })) {
                    ForEach(accounts) { Text($0.name).tag(UUID?.some($0.id)) }
                }
                DatePicker("Date", selection: $txn.date, displayedComponents: .date)
                if txn.source != .import {
                    HStack {
                        Text("Amount")
                        Spacer()
                        TextField("0", text: $amountText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .onSubmit(applyAmount)
                    }
                }
                TextField("Merchant", text: $txn.merchant)
                TextField("Notes", text: Binding(get: { txn.notes ?? "" }, set: { txn.notes = $0.isEmpty ? nil : $0 }), axis: .vertical)
            }
            Section("From the statement") {
                LabeledContent("Description") { Text(txn.rawDescription).multilineTextAlignment(.trailing) }
                if let c = txn.chargeDate { LabeledContent("Charged", value: c.formatted(date: .abbreviated, time: .omitted)) }
                if let o = txn.originalAmount, let cur = txn.originalCurrency { LabeledContent("Original", value: "\(cur) \(String(format: "%.2f", abs(o.double)))") }
                if let i = txn.installment { LabeledContent("Installment", value: i) }
                if let ic = txn.issuerCategory { LabeledContent("Issuer category", value: ic) }
                LabeledContent("Source", value: txn.source.rawValue.capitalized)
            }
            Section {
                Button("Delete transaction", role: .destructive) {
                    Store.deleteTxn(txn, ctx: ctx)
                    dismiss()
                }
            } footer: {
                if txn.importHash != nil && txn.kind == .transfer && (txn.merchant.hasPrefix("ATM withdrawal")) {
                    Text("This ATM withdrawal appears on both the bank and Cash accounts; deleting removes both.")
                }
            }
        }
        .navigationTitle("Transaction")
        .navigationBarTitleDisplayMode(.inline)
        .screenBackground()
        .onAppear { amountText = String(format: "%.2f", abs(txn.amount.double)) }
        .onDisappear { applyAmount(); save() }
        .sheet(isPresented: $picking) { CategoryPickerSheet(txn: txn) }
    }

    private func applyAmount() {
        guard txn.source != .import, let v = Money.parse(amountText) else { return }
        txn.amount = txn.kind == .income || txn.amount > 0 ? v : -v
    }

    private func save() { try? ctx.save() }
}

/// Category chooser that offers to remember the choice as a rule.
struct CategoryPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let txn: Txn
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @State private var remember = true
    @State private var applyAll = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Toggle("Remember for \(txn.merchant)", isOn: $remember)
                    Toggle("Update past transactions too", isOn: $applyAll)
                } footer: {
                    Text("Future imports from this merchant will use the category you pick.")
                }
                Section("Category") {
                    ForEach(categories.filter { !$0.isIncome || txn.amount > 0 }) { c in
                        Button {
                            Store.recategorize(txn, to: c.name, createRule: remember, applyToExisting: applyAll)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                CategoryIcon(name: c.name, size: 28)
                                Text(c.name).foregroundStyle(.primary)
                                Spacer()
                                if c.name == txn.categoryName { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.medium, .large])
    }
}
