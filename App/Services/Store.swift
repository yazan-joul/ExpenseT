import Foundation
import SwiftData
import ExpenseCore

/// Single shared SwiftData container — used by the app UI and by App Intents (which run in the app process).
@MainActor
enum Store {
    static let container: ModelContainer = {
        let schema = Schema(AppSchema.models)
        let inMemory = ProcessInfo.processInfo.arguments.contains("-inMemoryStore")
        let config = ModelConfiguration("ExpenseT", schema: schema, isStoredInMemoryOnly: inMemory)
        do {
            let c = try ModelContainer(for: schema, configurations: [config])
            seedIfNeeded(c.mainContext)
            return c
        } catch {
            fatalError("Could not open the database: \(error)")
        }
    }()

    /// Usable as a default argument; always accessed on the main thread (UI and App Intents' @MainActor perform).
    nonisolated static var context: ModelContext { MainActor.assumeIsolated { container.mainContext } }

    static func seedIfNeeded(_ ctx: ModelContext) {
        let existing = (try? ctx.fetch(FetchDescriptor<Category>())) ?? []
        let names = Set(existing.map(\.name))
        for (i, c) in DefaultCategories.all.enumerated() where !names.contains(c.name) {
            ctx.insert(Category(name: c.name, symbol: c.symbol, colorHex: c.colorHex, isIncome: c.isIncome, sortOrder: i))
        }
        let accounts = (try? ctx.fetch(FetchDescriptor<Account>())) ?? []
        if accounts.isEmpty {
            ctx.insert(Account(name: "Cash", kind: .cash, sortOrder: 0))
            ctx.insert(Account(name: "Child savings", kind: .childSavings, sortOrder: 1))
            ctx.insert(Account(name: "Pension", kind: .pension, sortOrder: 2))
            ctx.insert(Account(name: "Jamiya", kind: .jamiya, sortOrder: 3))
        }
        try? ctx.save()
    }

    // MARK: Queries

    static func accounts(_ ctx: ModelContext = context) -> [Account] {
        (try? ctx.fetch(FetchDescriptor<Account>(sortBy: [SortDescriptor(\.sortOrder), SortDescriptor(\.createdAt)]))) ?? []
    }

    static func cashAccount(_ ctx: ModelContext = context) -> Account {
        if let a = accounts(ctx).first(where: { $0.kind == .cash }) { return a }
        let a = Account(name: "Cash", kind: .cash)
        ctx.insert(a)
        return a
    }

    static func rules(_ ctx: ModelContext = context) -> [MerchantRuleSpec] {
        ((try? ctx.fetch(FetchDescriptor<MerchantRule>())) ?? []).map(\.spec)
    }

    static func categories(_ ctx: ModelContext = context) -> [Category] {
        (try? ctx.fetch(FetchDescriptor<Category>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
    }

    static func categorize(_ description: String, issuer: String? = nil, amount: Decimal, kind: TxnKind,
                           ctx: ModelContext = context) -> Categorization {
        Categorizer.categorize(description: description, issuerCategory: issuer, amount: amount, kind: kind, rules: rules(ctx))
    }

    static func recentMerchants(limit: Int = 12, ctx: ModelContext = context) -> [String] {
        var d = FetchDescriptor<Txn>(sortBy: [SortDescriptor(\.date, order: .reverse)])
        d.fetchLimit = 300
        let txns = (try? ctx.fetch(d)) ?? []
        var seen = Set<String>()
        var out: [String] = []
        for t in txns where t.kind == .expense && !t.merchant.isEmpty {
            let k = MerchantNormalizer.key(t.merchant)
            if seen.insert(k).inserted { out.append(t.merchant) }
            if out.count >= limit { break }
        }
        return out
    }

    // MARK: Mutations

    @discardableResult
    static func logExpense(amount: Decimal, merchant: String, category: String?, account: Account?, date: Date = Date(),
                           kind: TxnKind = .expense, notes: String? = nil, source: TxnSource, ctx: ModelContext = context) -> Txn {
        let acct = account ?? cashAccount(ctx)
        let signed: Decimal = (kind == .income) ? abs(amount) : -abs(amount)
        let cat = category ?? categorize(merchant, amount: signed, kind: kind, ctx: ctx).category
        let t = Txn(account: acct, date: date, amount: signed, rawDescription: merchant,
                    merchant: merchant.trimmingCharacters(in: .whitespaces), category: cat, kind: kind, source: source)
        t.notes = notes
        t.needsReview = cat == DefaultCategories.uncategorized
        ctx.insert(t)
        try? ctx.save()
        return t
    }

    /// Changes a transaction's category; optionally remembers it as a rule and applies it to the merchant's other transactions.
    static func recategorize(_ txn: Txn, to category: String, createRule: Bool, applyToExisting: Bool, ctx: ModelContext = context) {
        txn.categoryName = category
        txn.needsReview = false
        let key = MerchantNormalizer.key(txn.merchant)
        if createRule, !key.isEmpty {
            let all = (try? ctx.fetch(FetchDescriptor<MerchantRule>())) ?? []
            for r in all where MerchantNormalizer.key(r.pattern) == key { ctx.delete(r) }
            ctx.insert(MerchantRule(pattern: txn.merchant, categoryName: category, origin: "user"))
        }
        if applyToExisting, !key.isEmpty {
            let all = (try? ctx.fetch(FetchDescriptor<Txn>())) ?? []
            for t in all where t.kind == .expense && MerchantNormalizer.key(t.merchant) == key {
                t.categoryName = category
                t.needsReview = false
            }
        }
        try? ctx.save()
    }

    static func renameCategory(_ cat: Category, to newName: String, ctx: ModelContext = context) {
        let old = cat.name
        guard !newName.isEmpty, newName != old else { return }
        for t in (try? ctx.fetch(FetchDescriptor<Txn>())) ?? [] where t.categoryName == old { t.categoryName = newName }
        for r in (try? ctx.fetch(FetchDescriptor<MerchantRule>())) ?? [] where r.categoryName == old { r.categoryName = newName }
        cat.name = newName
        try? ctx.save()
    }

    static func deleteAllData(ctx: ModelContext = context) {
        try? ctx.delete(model: Txn.self)
        try? ctx.delete(model: BalanceSnapshot.self)
        try? ctx.delete(model: MerchantRule.self)
        try? ctx.delete(model: Jamiya.self)
        try? ctx.delete(model: Account.self)
        try? ctx.delete(model: Category.self)
        try? ctx.save()
        seedIfNeeded(ctx)
    }
}
