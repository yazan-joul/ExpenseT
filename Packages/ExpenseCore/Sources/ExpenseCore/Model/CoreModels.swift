import Foundation

public enum AccountKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case bank, creditCard, debitCard, cash, jamiya, childSavings, pension
    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bank: return "Bank account"
        case .creditCard: return "Credit card"
        case .debitCard: return "Debit card"
        case .cash: return "Cash"
        case .jamiya: return "Jamiya"
        case .childSavings: return "Child savings"
        case .pension: return "Pension"
        }
    }

    public var symbol: String {
        switch self {
        case .bank: return "building.columns"
        case .creditCard: return "creditcard"
        case .debitCard: return "creditcard.and.123"
        case .cash: return "banknote"
        case .jamiya: return "person.3"
        case .childSavings: return "figure.and.child.holdinghands"
        case .pension: return "chart.line.uptrend.xyaxis"
        }
    }

    /// Accounts whose transactions represent day-to-day spending.
    public var isSpendingAccount: Bool {
        switch self {
        case .bank, .creditCard, .debitCard, .cash: return true
        default: return false
        }
    }
}

public enum TxnKind: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Spending (negative) or a refund of spending (positive).
    case expense
    case income
    /// Money moving between your own accounts (card bill payment, ATM withdrawal). Never counted.
    case transfer
    /// Jamiya contributions/payouts and other savings movements. Never counted as spend/income.
    case savings
    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .expense: return "Expense"
        case .income: return "Income"
        case .transfer: return "Transfer"
        case .savings: return "Savings"
        }
    }
}

public enum TxnSource: String, Codable, Sendable {
    case `import`, manual, shortcut
}

public enum Provider: String, Codable, Sendable {
    case max = "Max"
    case discount = "Discount"
    case cal = "Cal"
    case genericCSV = "CSV"
}

/// Calendar day without a time zone — avoids off-by-one-day bugs when hashing/deduping.
public struct LocalDate: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int
    public let day: Int

    public init(year: Int, month: Int, day: Int) {
        self.year = year
        self.month = month
        self.day = day
    }

    public init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        self.init(year: c.year ?? 1970, month: c.month ?? 1, day: c.day ?? 1)
    }

    /// Excel serial date (1900 date system, Lotus leap-year bug compensated by the 1899-12-30 epoch).
    public init?(excelSerial: Double) {
        guard excelSerial > 59, excelSerial < 200_000 else { return nil }
        let days = Int(excelSerial.rounded(.down))
        self = LocalDate.fromDaysSinceEpoch(LocalDate.daysFromCivil(1899, 12, 30) + days)
    }

    public var daysSinceEpoch: Int { LocalDate.daysFromCivil(year, month, day) }

    public func adding(days: Int) -> LocalDate { LocalDate.fromDaysSinceEpoch(daysSinceEpoch + days) }

    public var monthKey: MonthKey { MonthKey(year: year, month: month) }

    public func date(calendar: Calendar = .current) -> Date {
        // Noon avoids DST edge cases when converted back to a calendar day.
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date(timeIntervalSince1970: 0)
    }

    public var description: String { String(format: "%04d-%02d-%02d", year, month, day) }

    public static func < (a: LocalDate, b: LocalDate) -> Bool { a.daysSinceEpoch < b.daysSinceEpoch }

    // Howard Hinnant's civil-from-days algorithms (days relative to 1970-01-01).
    static func daysFromCivil(_ y0: Int, _ m: Int, _ d: Int) -> Int {
        let y = m <= 2 ? y0 - 1 : y0
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let mp = (m + 9) % 12
        let doy = (153 * mp + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    static func fromDaysSinceEpoch(_ z0: Int) -> LocalDate {
        let z = z0 + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
        let y = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return LocalDate(year: m <= 2 ? y + 1 : y, month: m, day: d)
    }
}

public struct MonthKey: Hashable, Comparable, Codable, Sendable, CustomStringConvertible {
    public let year: Int
    public let month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public init(_ date: Date, calendar: Calendar = .current) {
        let c = calendar.dateComponents([.year, .month], from: date)
        self.init(year: c.year ?? 1970, month: c.month ?? 1)
    }

    public var index: Int { year * 12 + (month - 1) }
    public init(index: Int) { self.init(year: index / 12, month: index % 12 + 1) }
    public func adding(months: Int) -> MonthKey { MonthKey(index: index + months) }

    public var firstDay: LocalDate { LocalDate(year: year, month: month, day: 1) }

    public var shortName: String {
        let names = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        return names[month - 1]
    }

    public var longName: String { "\(shortName) \(year)" }
    public var description: String { String(format: "%04d-%02d", year, month) }
    public static func < (a: MonthKey, b: MonthKey) -> Bool { a.index < b.index }
}

/// Identifies which of your accounts a parsed row belongs to.
public struct AccountRef: Hashable, Codable, Sendable {
    public var kind: AccountKind
    /// Last 4 digits of a card, or a bank account number.
    public var identifier: String?
    public var suggestedName: String

    public init(kind: AccountKind, identifier: String?, suggestedName: String) {
        self.kind = kind
        self.identifier = identifier
        self.suggestedName = suggestedName
    }
}

/// One row read from a provider export, before categorization / dedup.
public struct ParsedTransaction: Hashable, Sendable {
    public var account: AccountRef
    public var date: LocalDate
    public var chargeDate: LocalDate?
    /// Signed amount in ILS. Negative = money out of this account.
    public var amount: Decimal
    public var originalAmount: Decimal?
    public var originalCurrency: String?
    public var rawDescription: String
    public var issuerCategory: String?
    public var installment: String?
    public var notes: String?
    public var balanceAfter: Decimal?
    public var kind: TxnKind
    /// For card bill payments seen on the bank statement: the card's last 4 digits.
    public var transferToCardLast4: String?
    public var isCashWithdrawal: Bool

    public init(account: AccountRef, date: LocalDate, chargeDate: LocalDate? = nil, amount: Decimal,
                originalAmount: Decimal? = nil, originalCurrency: String? = nil, rawDescription: String,
                issuerCategory: String? = nil, installment: String? = nil, notes: String? = nil,
                balanceAfter: Decimal? = nil, kind: TxnKind = .expense, transferToCardLast4: String? = nil,
                isCashWithdrawal: Bool = false) {
        self.account = account
        self.date = date
        self.chargeDate = chargeDate
        self.amount = amount
        self.originalAmount = originalAmount
        self.originalCurrency = originalCurrency
        self.rawDescription = rawDescription
        self.issuerCategory = issuerCategory
        self.installment = installment
        self.notes = notes
        self.balanceAfter = balanceAfter
        self.kind = kind
        self.transferToCardLast4 = transferToCardLast4
        self.isCashWithdrawal = isCashWithdrawal
    }

    public var merchant: String { MerchantNormalizer.displayName(rawDescription) }
}

public struct TotalCheck: Sendable, Hashable {
    public let label: String
    public let reported: Decimal
    public let computed: Decimal
    public var matches: Bool { abs(NSDecimalNumber(decimal: reported - computed).doubleValue) < 0.01 }
}

public struct ParsedStatement: Sendable {
    public var provider: Provider
    public var transactions: [ParsedTransaction]
    public var totalChecks: [TotalCheck]
    public var latestBalance: (account: AccountRef, date: LocalDate, balance: Decimal)?
    public var warnings: [String]
    /// True when the file doesn't say which account it belongs to (generic CSV) — the user must pick.
    public var needsAccountSelection: Bool
    /// CSV with a single signed amount column is read card-style (positive = purchase); for a bank account the
    /// signs must be flipped back. Files with separate debit/credit columns are already correct.
    public var flipSignsForBank: Bool = false

    public init(provider: Provider, transactions: [ParsedTransaction], totalChecks: [TotalCheck] = [],
                latestBalance: (account: AccountRef, date: LocalDate, balance: Decimal)? = nil,
                warnings: [String] = [], needsAccountSelection: Bool = false) {
        self.provider = provider
        self.transactions = transactions
        self.totalChecks = totalChecks
        self.latestBalance = latestBalance
        self.warnings = warnings
        self.needsAccountSelection = needsAccountSelection
    }

    public var accounts: [AccountRef] {
        var seen = Set<AccountRef>()
        var out: [AccountRef] = []
        for t in transactions where !seen.contains(t.account) {
            seen.insert(t.account)
            out.append(t.account)
        }
        return out
    }
}
