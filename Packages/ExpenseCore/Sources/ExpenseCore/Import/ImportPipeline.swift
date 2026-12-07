import Foundation

/// Pure, storage-agnostic import logic. The app feeds it what's already stored and persists the result.
public enum ImportPipeline {
    /// Stable dedup key. `accountKey` identifies the destination account (e.g. its UUID string).
    /// The occurrence index keeps genuine same-day duplicates (two ₪6 coffees) distinct.
    public static func dedupKey(accountKey: String, date: LocalDate, amount: Decimal, description: String, occurrence: Int) -> String {
        let cents = NSDecimalNumber(decimal: amount * 100).rounding(accordingToBehavior: nil).int64Value
        return "\(accountKey)|\(date)|\(cents)|\(MerchantNormalizer.key(description))|\(occurrence)"
    }

    /// Computes dedup keys for a batch, numbering identical (account, date, amount, merchant) tuples in file order.
    public static func dedupKeys(for txns: [ParsedTransaction], accountKey: (ParsedTransaction) -> String) -> [String] {
        var counts: [String: Int] = [:]
        return txns.map { t in
            let acct = accountKey(t)
            let base = dedupKey(accountKey: acct, date: t.date, amount: t.amount, description: t.rawDescription, occurrence: 0)
            let n = counts[base, default: 0]
            counts[base] = n + 1
            return dedupKey(accountKey: acct, date: t.date, amount: t.amount, description: t.rawDescription, occurrence: n)
        }
    }

    /// A manually-logged / Shortcut entry that may correspond to an imported statement line.
    public struct PendingEntry: Sendable, Hashable {
        public let id: String
        public let accountKey: String
        public let date: LocalDate
        public let amount: Decimal
        public init(id: String, accountKey: String, date: LocalDate, amount: Decimal) {
            self.id = id
            self.accountKey = accountKey
            self.date = date
            self.amount = amount
        }
    }

    /// Finds the best pending entry for an imported line: same account, |Δamount| ≤ ₪1, |Δdays| ≤ 3.
    public static func matchPending(accountKey: String, date: LocalDate, amount: Decimal,
                                    among pending: [PendingEntry], excluding used: Set<String>) -> PendingEntry? {
        let candidates = pending.filter { p in
            guard !used.contains(p.id), p.accountKey == accountKey else { return false }
            let dAmount = abs(NSDecimalNumber(decimal: p.amount - amount).doubleValue)
            let dDays = abs(p.date.daysSinceEpoch - date.daysSinceEpoch)
            return dAmount <= 1.0 && dDays <= 3
        }
        return candidates.min { a, b in
            let sa = abs(NSDecimalNumber(decimal: a.amount - amount).doubleValue) * 10 + Double(abs(a.date.daysSinceEpoch - date.daysSinceEpoch))
            let sb = abs(NSDecimalNumber(decimal: b.amount - amount).doubleValue) * 10 + Double(abs(b.date.daysSinceEpoch - date.daysSinceEpoch))
            return sa < sb
        }
    }
}
