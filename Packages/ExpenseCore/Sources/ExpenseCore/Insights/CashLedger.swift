import Foundation

/// One transaction on the Cash account, reduced to what cash math needs.
public struct CashEntry: Sendable, Hashable {
    /// Signed ILS. Negative = cash left the wallet.
    public let amount: Decimal
    /// The day it happened.
    public let date: LocalDate
    /// When it was entered into the app.
    public let createdAt: Date
    public let kind: TxnKind
    /// True for rows created by a statement import (ATM withdrawal mirrors).
    public let isImported: Bool

    public init(amount: Decimal, date: LocalDate, createdAt: Date, kind: TxnKind, isImported: Bool) {
        self.amount = amount
        self.date = date
        self.createdAt = createdAt
        self.kind = kind
        self.isImported = isImported
    }
}

public enum CashGap: Equatable, Sendable {
    /// The count matches what the app expected (within ₪1).
    case match
    /// Less cash than expected: spending you didn't log.
    case shortfall(Decimal)
    /// More cash than expected: cash you received, or a withdrawal the app doesn't know about.
    case surplus(Decimal)
}

public struct CashMonthFlow: Sendable, Equatable {
    /// Cash that came in from ATM withdrawals.
    public let withdrawn: Decimal
    /// Cash spending you logged (net of refunds).
    public let logged: Decimal
    /// Rough "not logged yet" figure. Cash can carry over between months, so it's a hint, not a fact.
    public var notLogged: Decimal { max(0, withdrawn - logged) }
}

public enum CashLedger {
    /// Whether an entry changed the wallet *after* a count made at `countedAt`.
    ///
    /// - Imported rows (ATM withdrawals) only have a day, and banks post them the same day or later, so a
    ///   withdrawal on the count day is assumed to be in the wallet already.
    /// - Hand-logged rows count if they were entered after the count and happened on or after the count day.
    ///   Something logged later for an earlier day was already missing from the wallet when you counted.
    public static func isAfterCount(_ e: CashEntry, countedAt: Date, calendar: Calendar = .current) -> Bool {
        let countDay = LocalDate(countedAt, calendar: calendar)
        if e.date > countDay { return true }
        if e.isImported { return false }
        return e.createdAt > countedAt && e.date == countDay
    }

    /// What should be in the wallet now: the last count plus every cash movement since.
    public static func expected(count: Decimal, countedAt: Date, entries: [CashEntry], calendar: Calendar = .current) -> Decimal {
        entries.filter { isAfterCount($0, countedAt: countedAt, calendar: calendar) }
            .reduce(count) { $0 + $1.amount }
    }

    public static func gap(expected: Decimal, counted: Decimal, tolerance: Decimal = 1) -> CashGap {
        let diff = counted - expected
        if abs(diff) <= tolerance { return .match }
        return diff < 0 ? .shortfall(-diff) : .surplus(diff)
    }

    /// ATM cash in vs logged cash spending for one month.
    public static func monthFlow(_ entries: [CashEntry], month: MonthKey) -> CashMonthFlow {
        let inMonth = entries.filter { $0.date.monthKey == month }
        let withdrawn = inMonth.filter { $0.kind == .transfer && $0.isImported && $0.amount > 0 }
            .reduce(Decimal(0)) { $0 + $1.amount }
        let logged = inMonth.filter { $0.kind == .expense }
            .reduce(Decimal(0)) { $0 - $1.amount }
        return CashMonthFlow(withdrawn: withdrawn, logged: max(0, logged))
    }
}
