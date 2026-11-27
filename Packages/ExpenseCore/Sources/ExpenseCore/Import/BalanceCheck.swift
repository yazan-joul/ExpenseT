import Foundation

/// Checks that a bank statement's running balance agrees with its transactions.
public enum BalanceCheck {
    public struct ChainBreak: Sendable, Hashable {
        public let date: LocalDate
        public let description: String
        /// Balance the previous line plus this amount gives.
        public let expected: Decimal
        /// Balance the statement prints on this line.
        public let actual: Decimal
        public var difference: Decimal { actual - expected }
    }

    /// Lines whose printed balance doesn't follow from the line before (±₪0.01).
    /// Works whether the file lists newest-first or oldest-first: it uses the order with fewer breaks.
    public static func chain(_ txns: [ParsedTransaction], tolerance: Decimal = Decimal(string: "0.01")!) -> [ChainBreak] {
        let rows = txns.filter { $0.balanceAfter != nil }
        guard rows.count > 1 else { return [] }
        func breaks(_ ordered: [ParsedTransaction]) -> [ChainBreak] {
            var out: [ChainBreak] = []
            for i in 1..<ordered.count {
                let prev = ordered[i - 1].balanceAfter!, cur = ordered[i]
                let expected = prev + cur.amount
                if abs(cur.balanceAfter! - expected) > tolerance {
                    out.append(ChainBreak(date: cur.date, description: cur.rawDescription, expected: expected, actual: cur.balanceAfter!))
                }
            }
            return out
        }
        let forward = breaks(rows)
        if forward.isEmpty { return [] }
        let backward = breaks(rows.reversed())
        return backward.count < forward.count ? backward : forward
    }

    /// Money missing between the last known balance and a new statement: positive means the new statement
    /// has more money than the transactions in between explain (e.g. a gap between two exports).
    /// Returns nil when they agree, or when the new statement doesn't start after the known balance.
    public static func continuity(previousBalance: Decimal, previousDate: LocalDate,
                                  rows: [ParsedTransaction], statementBalance: Decimal, statementDate: LocalDate,
                                  tolerance: Decimal = Decimal(string: "0.01")!) -> Decimal? {
        guard statementDate > previousDate else { return nil }
        let between = rows.filter { $0.date > previousDate && $0.date <= statementDate }
            .reduce(Decimal(0)) { $0 + $1.amount }
        let missing = statementBalance - (previousBalance + between)
        return abs(missing) <= tolerance ? nil : missing
    }
}
