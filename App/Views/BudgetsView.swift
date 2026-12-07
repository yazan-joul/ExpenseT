import SwiftUI
import SwiftData
import ExpenseCore

struct BudgetsView: View {
    @Environment(\.modelContext) private var ctx
    @Environment(\.categoryStyles) private var styles
    @Query(sort: \Txn.date, order: .reverse) private var txns: [Txn]
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @State private var offset = 0
    @State private var editing: Category?

    private var data: [InsightTxn] { txns.filter { $0.account?.kind.isSpendingAccount ?? true }.map(\.insight) }

    var body: some View {
        NavigationStack {
            ScrollView {
                content
            }
            .screenBackground()
            .navigationTitle("Budgets")
            .toolbar { MainToolbar() }
            .sheet(item: $editing) { c in
                BudgetEditor(category: c, suggestion: suggestion(for: c.name))
            }
        }
    }

    /// Average of the last 3 complete months, rounded up to the nearest ₪50.
    private func suggestion(for category: String) -> Double? {
        guard let ref = Insights.referenceMonth(data, today: LocalDate(Date())) else { return nil }
        let months = Set((0..<3).map { ref.adding(months: -$0) })
        let total = Insights.spendByCategory(data, in: months)[category] ?? 0
        guard total > 0 else { return nil }
        return (total / 3 / 50).rounded(.up) * 50
    }

    @ViewBuilder private var content: some View {
        let focus = MonthFocus(txns: txns, offset: offset)
        let month = focus.month
        let spent = Insights.spendByCategory(data, in: [month])
        let budgeted = categories.filter { ($0.monthlyBudget ?? 0) > 0 }
        let totalBudget = budgeted.compactMap(\.monthlyBudget).reduce(0, +)
        let budgetedSpent = budgeted.map { spent[$0.name] ?? 0 }.reduce(0, +)
        let unbudgeted = spent.filter { name, _ in !budgeted.contains { $0.name == name } }.sorted { $0.value > $1.value }

        VStack(spacing: 16) {
            MonthSwitcher(month: month, note: focus.note?.0, noteColor: focus.note?.1 ?? .secondary,
                          canGoForward: month < MonthKey(Date())) { offset += $0 }

            Card {
                ZStack(alignment: .bottom) {
                    BudgetGauge(segments: budgeted
                                    .map { GaugeSegment(name: $0.name, value: spent[$0.name] ?? 0, color: style($0.name).color) }
                                    .sorted { $0.value > $1.value },
                                budget: totalBudget)
                    VStack(spacing: 2) {
                        Text(totalBudget > 0 ? (budgetedSpent <= totalBudget ? "Left to spend" : "Over budget") : "No budgets yet")
                            .font(.caption).foregroundStyle(.secondary)
                        if totalBudget > 0 {
                            Text(Money.format(abs(totalBudget - budgetedSpent)))
                                .font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                                .foregroundStyle(budgetedSpent <= totalBudget ? Color.primary : Color.red)
                            Text("\(Money.format(budgetedSpent)) of \(Money.format(totalBudget))")
                                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.bottom, 6)
                }
                .padding(.horizontal, 8)
                if budgeted.isEmpty {
                    Button { suggestAll() } label: {
                        Label("Suggest budgets from my last 3 months", systemImage: "wand.and.stars")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                }
            }

            if !budgeted.isEmpty {
                Card {
                    HStack {
                        Text("CATEGORY").frame(maxWidth: .infinity, alignment: .leading)
                        Text("SPENT").frame(width: 62, alignment: .trailing)
                        Spacer().frame(width: 56)
                        Text("BUDGET").frame(width: 56, alignment: .trailing)
                    }
                    .font(.caption2.weight(.semibold)).tracking(0.6).foregroundStyle(.secondary)
                    ForEach(budgeted) { c in
                        budgetRow(c, spent: spent[c.name] ?? 0)
                        if c.id != budgeted.last?.id { Divider().opacity(0.5) }
                    }
                }
            }

            if !unbudgeted.isEmpty {
                Card {
                    SectionLabel(title: "Not budgeted", trailing: Money.format(unbudgeted.map(\.value).reduce(0, +)))
                    ForEach(unbudgeted, id: \.key) { name, value in
                        HStack(spacing: 12) {
                            CategoryIcon(name: name, size: 30)
                            Text(name).font(.subheadline).lineLimit(1)
                            Spacer()
                            Text(Money.format(value)).font(.subheadline.monospacedDigit())
                            if let c = categories.first(where: { $0.name == name }) {
                                Button("Set") { editing = c }
                                    .font(.caption.weight(.semibold))
                                    .buttonStyle(.bordered).buttonBorderShape(.capsule).controlSize(.small)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal)
        .padding(.bottom, 30)
    }

    private func style(_ name: String) -> CategoryStyle { styles[name] ?? CategoryStyle.lookup(name, in: categories) }

    private func budgetRow(_ c: Category, spent: Double) -> some View {
        let budget = c.monthlyBudget ?? 1
        let frac = min(spent / budget, 1)
        let color: Color = spent > budget ? .red : style(c.name).color
        return Button { editing = c } label: {
            HStack(spacing: 8) {
                CategoryIcon(name: c.name, size: 30)
                Text(c.name).font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(Money.format(spent)).font(.subheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(spent > budget ? .red : .primary)
                    .frame(width: 62, alignment: .trailing)
                    .lineLimit(1).minimumScaleFactor(0.75)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.1))
                    Capsule().fill(color.gradient).frame(width: max(4, 48 * frac))
                }
                .frame(width: 48, height: 6)
                .padding(.horizontal, 4)
                Text(Money.format(budget)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(width: 56, alignment: .trailing)
                    .lineLimit(1).minimumScaleFactor(0.75)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func suggestAll() {
        for c in categories where !c.isIncome && !["Transfers", "Savings", DefaultCategories.uncategorized].contains(c.name) {
            if let s = suggestion(for: c.name), s >= 50 { c.monthlyBudget = s }
        }
        try? ctx.save()
    }
}

struct BudgetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var ctx
    @Bindable var category: Category
    let suggestion: Double?
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        CategoryIcon(name: category.name, size: 40)
                        Text(category.name).font(.headline)
                    }
                    HStack {
                        Text("₪").foregroundStyle(.secondary)
                        TextField("Monthly budget", text: $text).keyboardType(.numberPad).font(.title2.weight(.semibold))
                    }
                } footer: {
                    if let suggestion { Text("Your last 3 months averaged about \(Money.format(suggestion)) a month.") }
                }
                if let suggestion {
                    Button("Use \(Money.format(suggestion))") { text = String(Int(suggestion)) }
                }
                if category.monthlyBudget != nil {
                    Button("Remove budget", role: .destructive) { category.monthlyBudget = nil; try? ctx.save(); dismiss() }
                }
            }
            .navigationTitle("Budget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        category.monthlyBudget = Double(text.filter(\.isNumber)).flatMap { $0 > 0 ? $0 : nil }
                        try? ctx.save()
                        dismiss()
                    }
                }
            }
            .onAppear { text = category.monthlyBudget.map { String(Int($0)) } ?? "" }
        }
        .presentationDetents([.medium])
    }
}
