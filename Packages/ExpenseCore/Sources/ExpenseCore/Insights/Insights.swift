import Foundation

/// Minimal transaction view used by the insights engine.
public struct InsightTxn: Sendable, Hashable {
    public let id: String
    public let date: LocalDate
    /// Signed ILS amount (negative = spend).
    public let amount: Decimal
    public let category: String
    public let merchant: String
    public let kind: TxnKind

    public init(id: String, date: LocalDate, amount: Decimal, category: String, merchant: String, kind: TxnKind) {
        self.id = id
        self.date = date
        self.amount = amount
        self.category = category
        self.merchant = merchant
        self.kind = kind
    }

    /// Positive spend value (refunds are negative spend).
    public var spend: Double { kind == .expense ? -NSDecimalNumber(decimal: amount).doubleValue : 0 }
}

public struct CategoryTrendAlert: Sendable, Hashable, Identifiable {
    public var id: String { category }
    public let category: String
    public let recentMonthlyAverage: Double
    public let baselineMonthlyAverage: Double
    public var changeRatio: Double { baselineMonthlyAverage > 0 ? recentMonthlyAverage / baselineMonthlyAverage - 1 : 1 }
}

public struct Anomaly: Sendable, Hashable, Identifiable {
    public var id: String { txnID }
    public let txnID: String
    public let merchant: String
    public let date: LocalDate
    public let amount: Double
    public let typical: Double
    public let reason: String
}

public struct RecurringCharge: Sendable, Hashable, Identifiable {
    public var id: String { merchant }
    public let merchant: String
    public let category: String
    public let typicalAmount: Double
    public let occurrences: Int
    public let lastDate: LocalDate
    public let nextExpected: LocalDate
}

public struct MerchantTotal: Sendable, Hashable, Identifiable {
    public var id: String { merchant }
    public let merchant: String
    public let total: Double
    public let count: Int
}

public struct PeriodSummary: Sendable {
    public struct Month: Sendable, Hashable, Identifiable {
        public var id: MonthKey { month }
        public let month: MonthKey
        public let spent: Double
        public let received: Double
    }
    public let start: LocalDate
    public let end: LocalDate
    /// Spending net of refunds.
    public let spent: Double
    /// Income (salary, transfers in from others). Transfers between your accounts and savings are excluded.
    public let received: Double
    public var net: Double { received - spent }
    public var savingsRate: Double? { received > 0 ? net / received : nil }
    public let spendByCategory: [String: Double]
    public let incomeByCategory: [String: Double]
    public let months: [Month]
    public let transactionCount: Int
    public var days: Int { end.daysSinceEpoch - start.daysSinceEpoch + 1 }
    public var dailyAverageSpend: Double { days > 0 ? spent / Double(days) : 0 }
}

public enum Insights {
    /// Totals for an inclusive date range.
    public static func summary(_ txns: [InsightTxn], from start: LocalDate, to end: LocalDate) -> PeriodSummary {
        let inRange = txns.filter { $0.date >= start && $0.date <= end }
        var spent = 0.0, received = 0.0
        var byCat: [String: Double] = [:], incomeByCat: [String: Double] = [:]
        var monthSpent: [MonthKey: Double] = [:], monthIncome: [MonthKey: Double] = [:]
        var count = 0
        for t in inRange {
            switch t.kind {
            case .expense:
                spent += t.spend
                byCat[t.category, default: 0] += t.spend
                monthSpent[t.date.monthKey, default: 0] += t.spend
                count += 1
            case .income:
                let v = NSDecimalNumber(decimal: t.amount).doubleValue
                received += v
                incomeByCat[t.category, default: 0] += v
                monthIncome[t.date.monthKey, default: 0] += v
                count += 1
            case .transfer, .savings:
                break
            }
        }
        var months: [PeriodSummary.Month] = []
        var m = start.monthKey
        while m <= end.monthKey {
            months.append(.init(month: m, spent: monthSpent[m] ?? 0, received: monthIncome[m] ?? 0))
            m = m.adding(months: 1)
        }
        return PeriodSummary(start: start, end: end, spent: spent, received: received,
                             spendByCategory: byCat.filter { $0.value > 0.005 }, incomeByCategory: incomeByCat,
                             months: months, transactionCount: count)
    }

    // MARK: Monthly totals

    public static func monthlySpend(_ txns: [InsightTxn]) -> [MonthKey: Double] {
        var out: [MonthKey: Double] = [:]
        for t in txns where t.kind == .expense { out[t.date.monthKey, default: 0] += t.spend }
        return out
    }

    public static func monthlyIncome(_ txns: [InsightTxn]) -> [MonthKey: Double] {
        var out: [MonthKey: Double] = [:]
        for t in txns where t.kind == .income { out[t.date.monthKey, default: 0] += NSDecimalNumber(decimal: t.amount).doubleValue }
        return out
    }

    public static func spendByCategory(_ txns: [InsightTxn], in months: Set<MonthKey>) -> [String: Double] {
        var out: [String: Double] = [:]
        for t in txns where t.kind == .expense && months.contains(t.date.monthKey) {
            out[t.category, default: 0] += t.spend
        }
        return out.filter { $0.value > 0.005 }
    }

    /// The latest *complete* month to analyze: the month before `today`, or the last month with data if older.
    public static func referenceMonth(_ txns: [InsightTxn], today: LocalDate) -> MonthKey? {
        guard let last = txns.filter({ $0.kind == .expense }).map(\.date).max() else { return nil }
        let previous = today.monthKey.adding(months: -1)
        if last.monthKey >= previous { return previous }
        // Stale data (e.g. an export that ends on Jan 5): a month the data stops early in is partial — skip it.
        return last.day >= 25 ? last.monthKey : last.monthKey.adding(months: -1)
    }

    // MARK: Trend alerts

    /// Alerts when a category's average over the last `recentMonths` complete months exceeds the average of the
    /// `baselineMonths` before that by more than `threshold` (default 20%) and by at least `minIncrease` shekels/month.
    public static func categoryTrendAlerts(_ txns: [InsightTxn], reference: MonthKey,
                                           recentMonths: Int = 2, baselineMonths: Int = 3,
                                           threshold: Double = 0.20, minIncrease: Double = 50) -> [CategoryTrendAlert] {
        let recent = Set((0..<recentMonths).map { reference.adding(months: -$0) })
        let baseline = Set((recentMonths..<(recentMonths + baselineMonths)).map { reference.adding(months: -$0) })
        let r = spendByCategory(txns, in: recent)
        let b = spendByCategory(txns, in: baseline)
        var alerts: [CategoryTrendAlert] = []
        for (cat, rTotal) in r {
            let rAvg = rTotal / Double(recentMonths)
            let bAvg = (b[cat] ?? 0) / Double(baselineMonths)
            guard rAvg - bAvg >= minIncrease else { continue }
            if bAvg == 0 || rAvg / bAvg - 1 > threshold {
                alerts.append(CategoryTrendAlert(category: cat, recentMonthlyAverage: rAvg, baselineMonthlyAverage: bAvg))
            }
        }
        return alerts.sorted { ($0.recentMonthlyAverage - $0.baselineMonthlyAverage) > ($1.recentMonthlyAverage - $1.baselineMonthlyAverage) }
    }

    /// Overall spending trend, same windows.
    public static func overallTrend(_ txns: [InsightTxn], reference: MonthKey,
                                    recentMonths: Int = 2, baselineMonths: Int = 3) -> CategoryTrendAlert? {
        let monthly = monthlySpend(txns)
        let rAvg = (0..<recentMonths).map { monthly[reference.adding(months: -$0)] ?? 0 }.reduce(0, +) / Double(recentMonths)
        let bAvg = (recentMonths..<(recentMonths + baselineMonths)).map { monthly[reference.adding(months: -$0)] ?? 0 }.reduce(0, +) / Double(baselineMonths)
        guard rAvg > 0 || bAvg > 0 else { return nil }
        return CategoryTrendAlert(category: "All spending", recentMonthlyAverage: rAvg, baselineMonthlyAverage: bAvg)
    }

    // MARK: Anomalies

    /// Unusually large purchases: ≥3× the merchant's median (with ≥3 prior purchases) or ≥3× the category median, and ≥ ₪200.
    public static func anomalies(_ txns: [InsightTxn], since: LocalDate, minAmount: Double = 200) -> [Anomaly] {
        let expenses = txns.filter { $0.kind == .expense && $0.spend > 0 }
        let byMerchant = Dictionary(grouping: expenses, by: { MerchantNormalizer.key($0.merchant) })
        let byCategory = Dictionary(grouping: expenses, by: \.category)
        var out: [Anomaly] = []
        for t in expenses where t.date >= since && t.spend >= minAmount {
            let mKey = MerchantNormalizer.key(t.merchant)
            let peers = (byMerchant[mKey] ?? []).filter { $0.id != t.id }.map(\.spend)
            if peers.count >= 3, let med = median(peers), t.spend >= 3 * med {
                out.append(Anomaly(txnID: t.id, merchant: t.merchant, date: t.date, amount: t.spend, typical: med,
                                   reason: "About \(Int((t.spend / med).rounded()))× your usual at this merchant"))
                continue
            }
            let catPeers = (byCategory[t.category] ?? []).filter { $0.id != t.id }.map(\.spend)
            if catPeers.count >= 5, let med = median(catPeers), t.spend >= 3 * med, t.category != DefaultCategories.uncategorized {
                out.append(Anomaly(txnID: t.id, merchant: t.merchant, date: t.date, amount: t.spend, typical: med,
                                   reason: "Large for \(t.category) (typical ₪\(Int(med.rounded())))"))
            }
        }
        return out.sorted { $0.date > $1.date }
    }

    // MARK: Recurring

    /// Charges seen in ≥3 distinct months with roughly monthly spacing and stable amounts.
    public static func recurring(_ txns: [InsightTxn]) -> [RecurringCharge] {
        let expenses = txns.filter { $0.kind == .expense && $0.spend > 0 }
        var out: [RecurringCharge] = []
        for (_, group) in Dictionary(grouping: expenses, by: { MerchantNormalizer.key($0.merchant) }) {
            guard group.count >= 3 else { continue }
            // Cluster by amount (subscriptions often have a few price points at one merchant).
            var clusters: [[InsightTxn]] = []
            for t in group.sorted(by: { $0.spend < $1.spend }) {
                if let lastIdx = clusters.indices.last, let ref = median(clusters[lastIdx].map(\.spend)),
                   abs(t.spend - ref) <= max(2.0, ref * 0.15) {
                    clusters[lastIdx].append(t)
                } else {
                    clusters.append([t])
                }
            }
            for c in clusters {
                let sorted = c.sorted { $0.date < $1.date }
                let months = Set(sorted.map(\.date.monthKey))
                guard months.count >= 3, sorted.count <= months.count + 1 else { continue }
                let gaps = zip(sorted.dropFirst(), sorted).map { Double($0.date.daysSinceEpoch - $1.date.daysSinceEpoch) }
                guard let medGap = median(gaps), (24...38).contains(medGap) else { continue }
                let last = sorted.last!
                out.append(RecurringCharge(merchant: last.merchant, category: last.category,
                                           typicalAmount: median(sorted.map(\.spend)) ?? last.spend,
                                           occurrences: sorted.count, lastDate: last.date,
                                           nextExpected: last.date.adding(days: Int(medGap.rounded()))))
            }
        }
        return out.sorted { $0.typicalAmount > $1.typicalAmount }
    }

    // MARK: Top merchants

    public static func topMerchants(_ txns: [InsightTxn], in months: Set<MonthKey>, limit: Int = 10) -> [MerchantTotal] {
        var totals: [String: (name: String, total: Double, count: Int)] = [:]
        for t in txns where t.kind == .expense && months.contains(t.date.monthKey) {
            let k = MerchantNormalizer.key(t.merchant)
            var e = totals[k] ?? (t.merchant, 0, 0)
            e.total += t.spend
            e.count += 1
            totals[k] = e
        }
        return totals.values.filter { $0.total > 0 }
            .sorted { $0.total > $1.total }
            .prefix(limit)
            .map { MerchantTotal(merchant: $0.name, total: $0.total, count: $0.count) }
    }

    static func median(_ xs: [Double]) -> Double? {
        guard !xs.isEmpty else { return nil }
        let s = xs.sorted()
        return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
    }
}
