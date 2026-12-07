import AppIntents
import SwiftData
import ExpenseCore

// MARK: - Account entity (so Shortcuts can offer your accounts)

struct AccountEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Account" }
    static var defaultQuery = AccountQuery()

    let id: UUID
    let name: String
    let kindName: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(kindName)") }
}

struct AccountQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [AccountEntity] {
        Store.accounts().filter { identifiers.contains($0.id) }.map(Self.entity)
    }

    @MainActor
    func suggestedEntities() async throws -> [AccountEntity] {
        Store.accounts().filter { !$0.isClosed && $0.kind.isSpendingAccount }.map(Self.entity)
    }

    @MainActor
    func defaultResult() async -> AccountEntity? {
        Self.entity(Store.cashAccount())
    }

    @MainActor static func entity(_ a: Account) -> AccountEntity {
        AccountEntity(id: a.id, name: a.name, kindName: a.kind.displayName)
    }
}

struct CategoryOptions: DynamicOptionsProvider {
    @MainActor
    func results() async throws -> [String] { DefaultCategories.expenseNames }
}

// MARK: - Log Expense

struct LogExpenseIntent: AppIntent {
    static var title: LocalizedStringResource { "Log Expense" }
    static var description: IntentDescription {
        IntentDescription("Records an expense in ExpenseT. Leave the category empty to auto-categorize from the merchant.")
    }
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "Amount", description: "Amount in shekels", inclusiveRange: (0.01, 1_000_000))
    var amount: Double

    @Parameter(title: "Merchant", default: "")
    var merchant: String

    @Parameter(title: "Category", optionsProvider: CategoryOptions())
    var category: String?

    @Parameter(title: "Account")
    var account: AccountEntity?

    @Parameter(title: "Notes")
    var notes: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Log \(\.$amount) at \(\.$merchant)") {
            \.$account
            \.$category
            \.$notes
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let acct = account.flatMap { e in Store.accounts().first { $0.id == e.id } } ?? Store.cashAccount()
        let name = merchant.trimmingCharacters(in: .whitespaces)
        let t = Store.logExpense(amount: Decimal(amount).rounded2, merchant: name.isEmpty ? "Expense" : name,
                                 category: (category?.isEmpty ?? true) ? nil : category, account: acct,
                                 notes: notes, source: .shortcut)
        return .result(dialog: "Logged \(Money.format(t.amount)) at \(t.merchant) (\(t.categoryName)) on \(acct.name).")
    }
}

// MARK: - Quick cash

struct LogCashIntent: AppIntent {
    static var title: LocalizedStringResource { "Log Cash" }
    static var description: IntentDescription { IntentDescription("Quickly records a cash expense.") }

    @Parameter(title: "Amount", inclusiveRange: (0.01, 1_000_000))
    var amount: Double

    @Parameter(title: "What for?", default: "")
    var merchant: String

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$amount) cash for \(\.$merchant)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let name = merchant.trimmingCharacters(in: .whitespaces)
        let t = Store.logExpense(amount: Decimal(amount).rounded2, merchant: name.isEmpty ? "Cash expense" : name,
                                 category: nil, account: Store.cashAccount(), source: .shortcut)
        return .result(dialog: "Logged \(Money.format(t.amount)) cash · \(t.categoryName).")
    }
}

// MARK: - Spending this month

struct MonthSpendingIntent: AppIntent {
    static var title: LocalizedStringResource { "Show Month Spending" }
    static var description: IntentDescription { IntentDescription("Tells you how much you've spent this month and how it compares to last month.") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ReturnsValue<Double> {
        let txns = ((try? Store.context.fetch(FetchDescriptor<Txn>())) ?? [])
            .filter { $0.account?.kind.isSpendingAccount ?? true }.map(\.insight)
        let monthly = Insights.monthlySpend(txns)
        let now = MonthKey(Date())
        let spent = monthly[now] ?? 0
        let last = monthly[now.adding(months: -1)] ?? 0
        return .result(value: spent, dialog: "You've spent \(Money.format(spent)) so far in \(now.shortName). Last month: \(Money.format(last)).")
    }
}

// MARK: - App Shortcuts (Siri phrases, Spotlight, Action button)

struct ExpenseTShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: LogExpenseIntent(), phrases: [
            "Log expense in \(.applicationName)",
            "Add expense in \(.applicationName)",
            "Log a purchase in \(.applicationName)",
        ], shortTitle: "Log Expense", systemImageName: "creditcard")
        AppShortcut(intent: LogCashIntent(), phrases: [
            "Log cash in \(.applicationName)",
            "I paid cash in \(.applicationName)",
        ], shortTitle: "Log Cash", systemImageName: "banknote")
        AppShortcut(intent: MonthSpendingIntent(), phrases: [
            "How much did I spend in \(.applicationName)",
            "Spending this month in \(.applicationName)",
        ], shortTitle: "Month Spending", systemImageName: "chart.bar")
        AppShortcut(intent: OpenQuickAddIntent(), phrases: [
            "Open quick add in \(.applicationName)",
        ], shortTitle: "Quick Add", systemImageName: "plus.circle")
    }
}

extension Decimal {
    var rounded2: Decimal {
        var v = self
        var r = Decimal()
        NSDecimalRound(&r, &v, 2, .plain)
        return r
    }
}
