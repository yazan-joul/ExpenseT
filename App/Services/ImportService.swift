import Foundation
import SwiftData
import ExpenseCore

/// Turns a parsed statement into a preview (new / duplicate / merge) and commits it to SwiftData.
@MainActor
final class ImportSession: ObservableObject, Identifiable {
    enum RowStatus: Equatable { case new, duplicate, merge(UUID) }

    struct Row: Identifiable {
        let id = UUID()
        let parsed: ParsedTransaction
        var dedupKey: String
        var status: RowStatus
        var categorization: Categorization
    }

    let id = UUID()
    let fileName: String
    let statement: ParsedStatement
    @Published var rows: [Row] = []
    /// AccountRef → existing account, or nil when it will be created.
    @Published var accountMap: [AccountRef: Account] = [:]
    /// For generic CSV files: the account the user picked.
    @Published var selectedAccount: Account? { didSet { rebuild() } }

    private let ctx: ModelContext

    init(fileName: String, statement: ParsedStatement, ctx: ModelContext = Store.context) {
        self.fileName = fileName
        self.statement = statement
        self.ctx = ctx
        resolveAccounts()
        if statement.needsAccountSelection {
            selectedAccount = Self.guessAccount(for: statement, ctx: ctx)
        }
        rebuild()
    }

    /// Lines whose printed running balance doesn't follow from the line before (bank files only).
    lazy var balanceBreaks: [BalanceCheck.ChainBreak] = BalanceCheck.chain(statement.transactions)
    var hasRunningBalance: Bool { statement.transactions.contains { $0.balanceAfter != nil } }

    /// Money the transactions can't explain between your last known bank balance and this statement's.
    var continuityGap: (amount: Decimal, from: LocalDate, to: LocalDate)? {
        guard let lb = statement.latestBalance, let acct = accountMap[lb.account] else { return nil }
        let end = lb.date
        guard let prev = acct.snapshots.filter({ LocalDate($0.date) < end }).max(by: { $0.date < $1.date }) else { return nil }
        let from = LocalDate(prev.date)
        guard let gap = BalanceCheck.continuity(previousBalance: prev.balance, previousDate: from,
                                                rows: statement.transactions.filter { $0.account == lb.account },
                                                statementBalance: lb.balance, statementDate: end) else { return nil }
        return (gap, from, end)
    }
    var continuityKnown: Bool {
        guard let lb = statement.latestBalance, let acct = accountMap[lb.account] else { return false }
        return acct.snapshots.contains { LocalDate($0.date) < lb.date }
    }

    var newCount: Int { rows.filter { $0.status == .new }.count }
    var duplicateCount: Int { rows.filter { $0.status == .duplicate }.count }
    var mergeCount: Int { rows.filter { if case .merge = $0.status { return true }; return false }.count }
    var transferCount: Int { rows.filter { $0.status != .duplicate && $0.parsed.kind == .transfer }.count }
    var incomeCount: Int { rows.filter { $0.status == .new && $0.parsed.kind == .income }.count }
    var uncategorizedCount: Int { rows.filter { $0.status == .new && $0.categorization.category == DefaultCategories.uncategorized }.count }
    var accountsToCreate: [AccountRef] {
        statement.needsAccountSelection ? [] : statement.accounts.filter { accountMap[$0] == nil }
    }
    var dateRange: ClosedRange<LocalDate>? {
        guard let a = rows.map(\.parsed.date).min(), let b = rows.map(\.parsed.date).max() else { return nil }
        return a...b
    }

    private func resolveAccounts() {
        let accounts = Store.accounts(ctx)
        for ref in statement.accounts {
            accountMap[ref] = Self.match(ref, in: accounts)
        }
    }

    /// For CSV re-exports: the card whose already-imported rows overlap the file most; otherwise the first open card.
    static func guessAccount(for statement: ParsedStatement, ctx: ModelContext) -> Account? {
        let cards = Store.accounts(ctx).filter { $0.kind == .debitCard || $0.kind == .creditCard }
        let candidates = cards + Store.accounts(ctx).filter { $0.kind == .bank }
        let hashes = Set(((try? ctx.fetch(FetchDescriptor<Txn>())) ?? []).compactMap(\.importHash))
        var best: (Account, Int)?
        for a in candidates {
            let keys = ImportPipeline.dedupKeys(for: transactions(statement, for: a)) { _ in a.key }
            let overlap = keys.filter { hashes.contains($0) }.count
            if overlap > (best?.1 ?? 0) { best = (a, overlap) }
        }
        return best?.0 ?? cards.first { !$0.isClosed } ?? cards.first
    }

    static func match(_ ref: AccountRef, in accounts: [Account]) -> Account? {
        guard let ident = ref.identifier, !ident.isEmpty else {
            return accounts.first { $0.kind == ref.kind && ($0.identifier ?? "").isEmpty && !ref.suggestedName.isEmpty && $0.name == ref.suggestedName }
        }
        let isCard: (AccountKind) -> Bool = { $0 == .creditCard || $0 == .debitCard }
        return accounts.first { a in
            guard let ai = a.identifier, !ai.isEmpty else { return false }
            let sameFamily = a.kind == ref.kind || (isCard(a.kind) && isCard(ref.kind))
            return sameFamily && (ai == ident || ai.hasSuffix(ident) || ident.hasSuffix(ai))
        }
    }

    private func accountKey(for t: ParsedTransaction) -> String {
        if statement.needsAccountSelection { return selectedAccount?.key ?? "unselected" }
        if let a = accountMap[t.account] { return a.key }
        return "new:\(t.account.kind.rawValue):\(t.account.identifier ?? t.account.suggestedName)"
    }

    /// The file's rows as they'll be stored. A CSV assigned to a bank account is re-read with bank rules
    /// (natural signs, card payments and ATM withdrawals become transfers).
    var effectiveTransactions: [ParsedTransaction] {
        Self.transactions(statement, for: statement.needsAccountSelection ? selectedAccount : nil)
    }

    static func transactions(_ statement: ParsedStatement, for account: Account?) -> [ParsedTransaction] {
        guard statement.needsAccountSelection, let account, account.kind == .bank else { return statement.transactions }
        let ref = AccountRef(kind: .bank, identifier: account.identifier, suggestedName: account.name)
        return BankLineClassifier.reinterpretAsBank(statement.transactions, account: ref, flipSigns: statement.flipSignsForBank)
    }

    func rebuild() {
        let txns = effectiveTransactions
        let keys = ImportPipeline.dedupKeys(for: txns, accountKey: accountKey)
        let all = (try? ctx.fetch(FetchDescriptor<Txn>())) ?? []
        let existingHashes = Set(all.compactMap(\.importHash))

        // Hand-logged entries that might be the same purchase as a statement line.
        let pending = all.filter { $0.importHash == nil && $0.source != .import && $0.account != nil }
        let pendingEntries = pending.map {
            ImportPipeline.PendingEntry(id: $0.id.uuidString, accountKey: $0.account!.key, date: $0.localDate, amount: $0.amount)
        }
        let rules = Store.rules(ctx)
        var used = Set<String>()

        rows = zip(txns, keys).map { t, key in
            let cat = Categorizer.categorize(description: t.rawDescription, issuerCategory: t.issuerCategory,
                                             amount: t.amount, kind: t.kind, rules: rules)
            if existingHashes.contains(key) {
                return Row(parsed: t, dedupKey: key, status: .duplicate, categorization: cat)
            }
            if let m = ImportPipeline.matchPending(accountKey: accountKey(for: t), date: t.date, amount: t.amount,
                                                   among: pendingEntries, excluding: used), let uuid = UUID(uuidString: m.id) {
                used.insert(m.id)
                return Row(parsed: t, dedupKey: key, status: .merge(uuid), categorization: cat)
            }
            return Row(parsed: t, dedupKey: key, status: .new, categorization: cat)
        }
    }

    struct Result {
        var inserted: Int
        var merged: Int
        var duplicates: Int
        var uncategorizedMerchants: [String]
    }

    /// Writes new rows, merges matched hand-logged entries, creates missing accounts and balance snapshots.
    func commit() -> Result {
        var accounts = Store.accounts(ctx)
        // Create accounts the statement mentions but you don't have yet.
        if !statement.needsAccountSelection {
            for ref in statement.accounts where accountMap[ref] == nil {
                let a = Account(name: ref.suggestedName, kind: ref.kind, identifier: ref.identifier, sortOrder: accounts.count)
                ctx.insert(a)
                accounts.append(a)
                accountMap[ref] = a
            }
            rebuild() // recompute keys with real account ids
        }
        let all = (try? ctx.fetch(FetchDescriptor<Txn>())) ?? []
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        var existingHashes = Set(all.compactMap(\.importHash))
        let cash = Store.cashAccount(ctx)

        var inserted = 0, merged = 0, dups = 0
        var uncategorized = Set<String>()
        for row in rows {
            let p = row.parsed
            let account = statement.needsAccountSelection ? selectedAccount : accountMap[p.account]
            var status = row.status
            if case .merge(let id) = status, byID[id] == nil { status = .new }
            switch status {
            case .duplicate:
                dups += 1
                continue
            case .merge(let id):
                let t = byID[id]!
                // Statement wins on the facts; your category and notes are kept.
                t.importHash = row.dedupKey
                t.amount = p.amount
                t.chargeDate = p.chargeDate?.date()
                t.rawDescription = p.rawDescription
                t.issuerCategory = p.issuerCategory
                t.installment = p.installment
                t.originalAmount = p.originalAmount
                t.originalCurrency = p.originalCurrency
                t.source = .import
                existingHashes.insert(row.dedupKey)
                merged += 1
                // A hand-logged bank entry that turns out to be an ATM withdrawal: make it a transfer to Cash.
                if p.isCashWithdrawal {
                    t.kind = .transfer
                    t.categoryName = "Transfers"
                    t.merchant = "ATM withdrawal → Cash"
                    t.needsReview = false
                    if !existingHashes.contains(row.dedupKey + "|cash"), Store.makeCashMirror(for: t, cash: cash, ctx: ctx) != nil {
                        existingHashes.insert(row.dedupKey + "|cash")
                    }
                }
            case .new:
                guard !existingHashes.contains(row.dedupKey) else { dups += 1; continue }
                let cat = row.categorization
                let kind = cat.kind ?? p.kind
                let t = Txn(account: account, date: p.date.date(), amount: p.amount, rawDescription: p.rawDescription,
                            category: cat.category, kind: kind, source: .import)
                t.chargeDate = p.chargeDate?.date()
                t.originalAmount = p.originalAmount
                t.originalCurrency = p.originalCurrency
                t.issuerCategory = p.issuerCategory
                t.installment = p.installment
                t.notes = p.notes
                t.importHash = row.dedupKey
                t.needsReview = kind == .expense && cat.category == DefaultCategories.uncategorized
                if t.needsReview { uncategorized.insert(t.merchant) }
                // Readable names for money moving between your own accounts.
                if let last4 = p.transferToCardLast4 {
                    let card = accounts.first { ($0.kind == .creditCard || $0.kind == .debitCard) && ($0.identifier ?? "").hasSuffix(last4) }
                    t.merchant = "Card payment → \(card?.name ?? "card •\(last4)")"
                } else if p.isCashWithdrawal {
                    t.merchant = "ATM withdrawal → Cash"
                }
                ctx.insert(t)
                existingHashes.insert(row.dedupKey)
                inserted += 1

                // ATM withdrawal: the money lands in your Cash account.
                if p.isCashWithdrawal, !existingHashes.contains(row.dedupKey + "|cash"),
                   Store.makeCashMirror(for: t, cash: cash, ctx: ctx) != nil {
                    existingHashes.insert(row.dedupKey + "|cash")
                }
            }
        }

        if let lb = statement.latestBalance, let acct = accountMap[lb.account] {
            let day = lb.date.date()
            let exists = acct.snapshots.contains { Calendar.current.isDate($0.date, inSameDayAs: day) }
            if !exists { ctx.insert(BalanceSnapshot(account: acct, date: day, balance: lb.balance, note: "From \(statement.provider.rawValue) statement")) }
        }
        try? ctx.save()
        Store.repairCashMirrors(ctx: ctx)
        return Result(inserted: inserted, merged: merged, duplicates: dups, uncategorizedMerchants: uncategorized.sorted())
    }
}

/// Runs the optional Claude categorization for merchants nothing else recognized.
@MainActor
enum AICategorization {
    static func run(merchants: [String], ctx: ModelContext = Store.context) async throws -> Int {
        guard let key = Keychain.apiKey, !key.isEmpty, !merchants.isEmpty else { return 0 }
        let categories = DefaultCategories.expenseNames + [DefaultCategories.uncategorized]
        let result = try await ClaudeCategorizer(apiKey: key).categorize(merchants: merchants, categories: categories)
        var updated = 0
        let all = (try? ctx.fetch(FetchDescriptor<Txn>())) ?? []
        for (merchant, category) in result where category != DefaultCategories.uncategorized {
            ctx.insert(MerchantRule(pattern: merchant, categoryName: category, origin: "ai"))
            let key = MerchantNormalizer.key(merchant)
            for t in all where t.categoryName == DefaultCategories.uncategorized && MerchantNormalizer.key(t.merchant) == key {
                t.categoryName = category
                t.needsReview = false
                updated += 1
            }
        }
        try? ctx.save()
        return updated
    }
}
