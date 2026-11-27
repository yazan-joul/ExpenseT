import Foundation
import SwiftData
import ExpenseCore

@Model
final class Account {
    var id: UUID = UUID()
    var name: String = ""
    var kindRaw: String = AccountKind.cash.rawValue
    /// Card last-4 digits or bank account number.
    var identifier: String?
    var isClosed: Bool = false
    var sortOrder: Int = 0
    var createdAt: Date = Date()

    @Relationship(deleteRule: .cascade, inverse: \Txn.account) var txns: [Txn] = []
    @Relationship(deleteRule: .cascade, inverse: \BalanceSnapshot.account) var snapshots: [BalanceSnapshot] = []

    init(name: String, kind: AccountKind, identifier: String? = nil, isClosed: Bool = false, sortOrder: Int = 0) {
        self.id = UUID()
        self.name = name
        self.kindRaw = kind.rawValue
        self.identifier = identifier
        self.isClosed = isClosed
        self.sortOrder = sortOrder
    }

    var kind: AccountKind {
        get { AccountKind(rawValue: kindRaw) ?? .cash }
        set { kindRaw = newValue.rawValue }
    }

    var key: String { id.uuidString }

    var shortIdentifier: String? {
        guard let identifier, !identifier.isEmpty else { return nil }
        return String(identifier.suffix(4))
    }

    var latestSnapshot: BalanceSnapshot? { snapshots.max { $0.date < $1.date } }

    /// Latest snapshot + transactions after it; for cash with no snapshot, the running sum.
    var estimatedBalance: Decimal? {
        switch kind {
        case .creditCard, .debitCard:
            return nil
        default:
            if kind == .cash, let snap = latestSnapshot {
                // Cash: last wallet count + movements since, with the count-day timing rule.
                let entries = txns.map { CashEntry(amount: $0.amount, date: $0.localDate, createdAt: $0.createdAt,
                                                   kind: $0.kind, isImported: $0.source == .import) }
                return CashLedger.expected(count: snap.balance, countedAt: snap.date, entries: entries)
            }
            if let snap = latestSnapshot {
                // Bank snapshots come from statement imports, so only add entries logged by hand since then.
                let after = txns.filter { $0.date > snap.date && (kind != .bank || $0.source != .import) }
                    .reduce(Decimal(0)) { $0 + $1.amount }
                return snap.balance + after
            }
            // Cash needs a starting count: past ATM withdrawals alone would overstate it.
            if kind == .jamiya { return txns.reduce(Decimal(0)) { $0 + $1.amount } }
            return nil
        }
    }
}

@Model
final class Txn {
    var id: UUID = UUID()
    var date: Date = Date()
    var chargeDate: Date?
    /// Signed ILS. Negative = money out of the account.
    var amount: Decimal = 0
    var originalAmount: Decimal?
    var originalCurrency: String?
    var rawDescription: String = ""
    var merchant: String = ""
    var categoryName: String = DefaultCategories.uncategorized
    var kindRaw: String = TxnKind.expense.rawValue
    var sourceRaw: String = TxnSource.manual.rawValue
    var installment: String?
    var issuerCategory: String?
    var importHash: String?
    var notes: String?
    var needsReview: Bool = false
    var createdAt: Date = Date()
    var account: Account?

    init(account: Account?, date: Date, amount: Decimal, rawDescription: String, merchant: String? = nil,
         category: String, kind: TxnKind, source: TxnSource) {
        self.id = UUID()
        self.account = account
        self.date = date
        self.amount = amount
        self.rawDescription = rawDescription
        self.merchant = merchant ?? MerchantNormalizer.displayName(rawDescription)
        self.categoryName = category
        self.kindRaw = kind.rawValue
        self.sourceRaw = source.rawValue
        self.createdAt = Date()
    }

    var kind: TxnKind {
        get { TxnKind(rawValue: kindRaw) ?? .expense }
        set { kindRaw = newValue.rawValue }
    }

    var source: TxnSource {
        get { TxnSource(rawValue: sourceRaw) ?? .manual }
        set { sourceRaw = newValue.rawValue }
    }

    var localDate: LocalDate { LocalDate(date) }

    var insight: InsightTxn {
        InsightTxn(id: id.uuidString, date: localDate, amount: amount, category: categoryName, merchant: merchant, kind: kind)
    }
}

@Model
final class Category {
    @Attribute(.unique) var name: String = ""
    var symbol: String = "tag"
    var colorHex: String = "#9E9E9E"
    var monthlyBudget: Double?
    var isIncome: Bool = false
    var sortOrder: Int = 0

    init(name: String, symbol: String, colorHex: String, isIncome: Bool, sortOrder: Int) {
        self.name = name
        self.symbol = symbol
        self.colorHex = colorHex
        self.isIncome = isIncome
        self.sortOrder = sortOrder
    }
}

@Model
final class MerchantRule {
    var id: UUID = UUID()
    var pattern: String = ""
    var categoryName: String = ""
    var kindRaw: String?
    /// "user" or "ai"
    var origin: String = "user"
    var createdAt: Date = Date()

    init(pattern: String, categoryName: String, kind: TxnKind? = nil, origin: String = "user") {
        self.id = UUID()
        self.pattern = pattern
        self.categoryName = categoryName
        self.kindRaw = kind?.rawValue
        self.origin = origin
    }

    var spec: MerchantRuleSpec {
        MerchantRuleSpec(pattern: pattern, category: categoryName, kind: kindRaw.flatMap(TxnKind.init(rawValue:)))
    }
}

@Model
final class BalanceSnapshot {
    var id: UUID = UUID()
    var date: Date = Date()
    var balance: Decimal = 0
    var note: String?
    var account: Account?

    init(account: Account, date: Date, balance: Decimal, note: String? = nil) {
        self.id = UUID()
        self.account = account
        self.date = date
        self.balance = balance
        self.note = note
    }
}

@Model
final class Jamiya {
    var id: UUID = UUID()
    var name: String = "Jamiya"
    var monthlyAmount: Decimal = 500
    /// First day of the first contribution month.
    var startMonth: Date = Date()
    var months: Int = 12
    /// 1-based month number in which you receive the payout.
    var payoutMonthNumber: Int = 12
    var payoutAmount: Decimal = 6000
    /// 1-based month numbers already paid.
    var paidMonths: [Int] = []
    var payoutReceived: Bool = false

    init(name: String, monthlyAmount: Decimal, startMonth: Date, months: Int, payoutMonthNumber: Int, payoutAmount: Decimal) {
        self.id = UUID()
        self.name = name
        self.monthlyAmount = monthlyAmount
        self.startMonth = startMonth
        self.months = months
        self.payoutMonthNumber = payoutMonthNumber
        self.payoutAmount = payoutAmount
    }

    var startKey: MonthKey { MonthKey(startMonth) }
    func monthKey(number: Int) -> MonthKey { startKey.adding(months: number - 1) }
    var payoutMonth: MonthKey { monthKey(number: payoutMonthNumber) }
    var paidIn: Decimal { monthlyAmount * Decimal(paidMonths.count) }

    /// The month number for "now" (clamped to 1...months).
    var currentMonthNumber: Int {
        let n = MonthKey(Date()).index - startKey.index + 1
        return min(max(n, 1), months)
    }
}

enum AppSchema {
    static let models: [any PersistentModel.Type] = [Account.self, Txn.self, Category.self, MerchantRule.self, BalanceSnapshot.self, Jamiya.self]
}
