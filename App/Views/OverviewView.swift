import SwiftUI
import SwiftData
import ExpenseCore

/// Shared month logic: defaults to the current month, or the latest month with data when you're behind on imports.
struct MonthFocus {
    let txns: [Txn]
    var offset: Int

    var base: MonthKey {
        let now = MonthKey(Date())
        let latest = txns.first(where: { $0.kind == .expense })?.localDate.monthKey
        if let latest, latest < now, !txns.contains(where: { $0.kind == .expense && $0.localDate.monthKey == now }) { return latest }
        return now
    }

    var month: MonthKey { base.adding(months: offset) }

    /// Day the month's data runs through when it's incomplete (current month, or an export that stops early).
    var cutoffDay: Int? {
        let today = LocalDate(Date())
        if month == today.monthKey { return today.day }
        if let last = txns.first?.localDate, last.monthKey == month, last.day < 25 { return last.day }
        return nil
    }

    var note: (String, Color)? {
        if let last = txns.first?.localDate, last.monthKey == month, month != MonthKey(Date()), last.day < 25 {
            return ("partial · data through \(last.date().formatted(.dateTime.day().month(.abbreviated)))", .orange)
        }
        if month != MonthKey(Date()) && offset == 0 { return ("latest month with data", .secondary) }
        return nil
    }
}

struct OverviewView: View {
    @EnvironmentObject private var router: AppRouter
    @Environment(\.categoryStyles) private var styles
    @Query(sort: \Txn.date, order: .reverse) private var txns: [Txn]
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @Query(sort: \Account.sortOrder) private var accounts: [Account]
    @State private var offset = 0

    private var insightTxns: [InsightTxn] { txns.filter { $0.account?.kind.isSpendingAccount ?? true }.map(\.insight) }

    var body: some View {
        NavigationStack {
            ScrollView {
                if txns.isEmpty {
                    EmptyStateView(title: "Welcome to ExpenseT",
                                   message: "Import a Max, Cal or Discount export, or log a cash expense with +.",
                                   symbol: "sparkles", actionTitle: "Import a statement") { router.showImporter = true }
                        .padding(.top, 80)
                } else {
                    content
                }
            }
            .screenBackground()
            .navigationTitle("Overview")
            .toolbar { MainToolbar() }
        }
    }

    @ViewBuilder private var content: some View {
        let focus = MonthFocus(txns: txns, offset: offset)
        let month = focus.month
        let data = insightTxns
        let summary = Insights.summary(data, from: month.firstDay, to: month.adding(months: 1).firstDay.adding(days: -1))
        let cutoff = focus.cutoffDay
        let lastSame = spend(data, month.adding(months: -1), throughDay: cutoff)
        let avgSame = (1...3).map { spend(data, month.adding(months: -$0), throughDay: cutoff) }.reduce(0, +) / 3
        let slices = DonutData.slices(summary.spendByCategory, styles: styles)

        VStack(spacing: 16) {
            MonthSwitcher(month: month, note: focus.note?.0, noteColor: focus.note?.1 ?? .secondary,
                          canGoForward: month < MonthKey(Date())) { offset += $0 }

            // Hero
            Card {
                Text("Spent this month").font(.subheadline).foregroundStyle(.secondary)
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(Money.format(summary.spent))
                        .font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                    changeChip(summary.spent, lastSame, label: cutoff == nil ? "vs last month" : "vs same days")
                }
                HStack(spacing: 10) {
                    StatPill(label: "Received", value: Money.format(summary.received), color: .green, symbol: "arrow.down")
                    StatPill(label: summary.net >= 0 ? "Saved" : "Overspent", value: Money.format(abs(summary.net)),
                             color: summary.net >= 0 ? .teal : .red, symbol: summary.net >= 0 ? "leaf" : "exclamationmark")
                    StatPill(label: "3-mo avg", value: Money.format(avgSame), symbol: "chart.bar")
                }
            }

            if let cash = accounts.first(where: { $0.kind == .cash }) {
                CashCard(cash: cash, month: month) { router.showCashCount = true }
            }

            // Where it went
            if !slices.isEmpty {
                Card {
                    SectionLabel(title: "Where it went", trailing: "\(summary.transactionCount) transactions")
                    CategoryDonut(slices: slices, size: 140)
                    Button { router.selectedTab = .reports } label: {
                        Label("Full report", systemImage: "chart.pie").font(.subheadline.weight(.medium))
                    }
                }
            }

            insightCarousel(data, month: month)

            budgetTeaser(summary)
        }
        .padding(.horizontal)
        .padding(.bottom, 30)
    }

    // MARK: Pieces

    private func spend(_ data: [InsightTxn], _ m: MonthKey, throughDay day: Int?) -> Double {
        data.filter { $0.kind == .expense && $0.date.monthKey == m && (day == nil || $0.date.day <= day!) }.reduce(0) { $0 + $1.spend }
    }

    private func changeChip(_ value: Double, _ base: Double, label: String) -> some View {
        let up = value > base
        let pct = base > 0 ? Int((abs(value - base) / base * 100).rounded()) : nil
        return HStack(spacing: 3) {
            Image(systemName: up ? "arrow.up.right" : "arrow.down.right")
            Text(pct.map { "\($0)%" } ?? "new")
        }
        .font(.caption.weight(.bold))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background((up ? Color.red : Color.green).opacity(0.15), in: Capsule())
        .foregroundStyle(up ? .red : .green)
        .accessibilityLabel("\(up ? "Up" : "Down") \(pct ?? 0) percent \(label)")
    }

    private struct InsightItem: Identifiable {
        let id = UUID()
        let symbol: String
        let color: Color
        let title: String
        let detail: String
        var action: (() -> Void)?
    }

    @ViewBuilder private func insightCarousel(_ data: [InsightTxn], month: MonthKey) -> some View {
        let items = insights(data, month: month)
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(title: "Insights").padding(.horizontal, 4)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(items) { item in
                            Button { item.action?() } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    Image(systemName: item.symbol)
                                        .font(.headline)
                                        .foregroundStyle(.white)
                                        .frame(width: 36, height: 36)
                                        .background(item.color.gradient, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
                                    Text(item.detail).font(.caption).foregroundStyle(.secondary).lineLimit(3).multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .frame(width: 190, height: 150, alignment: .topLeading)
                                .padding(14)
                                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .scrollClipDisabled()
            }
        }
    }

    private func insights(_ data: [InsightTxn], month: MonthKey) -> [InsightItem] {
        var items: [InsightItem] = []
        let goReports = { router.selectedTab = .reports }
        if let ref = Insights.referenceMonth(data, today: LocalDate(Date())) {
            if let o = Insights.overallTrend(data, reference: ref), o.baselineMonthlyAverage > 0 {
                let pct = Int((o.changeRatio * 100).rounded())
                items.append(InsightItem(symbol: pct > 0 ? "arrow.up.right" : "arrow.down.right", color: pct > 20 ? .red : .green,
                                         title: "Spending \(pct >= 0 ? "up" : "down") \(abs(pct))%",
                                         detail: "Last 2 months: \(Money.format(o.recentMonthlyAverage))/mo vs \(Money.format(o.baselineMonthlyAverage)) before.",
                                         action: goReports))
            }
            for a in Insights.categoryTrendAlerts(data, reference: ref).prefix(3) {
                items.append(InsightItem(symbol: CategoryStyle.lookup(a.category, in: categories).symbol,
                                         color: CategoryStyle.lookup(a.category, in: categories).color,
                                         title: "\(a.category) \(a.baselineMonthlyAverage > 0 ? "+\(Int((a.changeRatio * 100).rounded()))%" : "is new")",
                                         detail: "\(Money.format(a.recentMonthlyAverage))/mo lately vs \(Money.format(a.baselineMonthlyAverage)) before.",
                                         action: goReports))
            }
        }
        let today = LocalDate(Date())
        for r in Insights.recurring(data) where r.nextExpected >= today && r.nextExpected <= today.adding(days: 10) {
            items.append(InsightItem(symbol: "repeat", color: .indigo, title: "\(MerchantText.short(r.merchant, max: 18)) soon",
                                     detail: "About \(Money.format(r.typicalAmount, cents: true)) around \(r.nextExpected.date().formatted(.dateTime.day().month(.abbreviated))).",
                                     action: goReports))
        }
        let review = txns.filter(\.needsReview).count
        if review > 0 {
            items.append(InsightItem(symbol: "questionmark", color: .blue, title: "\(review) to review",
                                     detail: "No confident category. Fixing one teaches the app.",
                                     action: { router.selectedTab = .transactions }))
        }
        return items
    }

    @ViewBuilder private func budgetTeaser(_ summary: PeriodSummary) -> some View {
        let budgeted = categories.filter { ($0.monthlyBudget ?? 0) > 0 }
        Button { router.selectedTab = .budgets } label: {
            Card {
                HStack {
                    Image(systemName: "gauge.with.dots.needle.50percent").font(.title3).foregroundStyle(Color.accentColor)
                    if budgeted.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Set monthly budgets").font(.subheadline.weight(.semibold))
                            Text("ExpenseT can suggest them from your last 3 months.").font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        let budget = budgeted.compactMap(\.monthlyBudget).reduce(0, +)
                        let used = budgeted.map { summary.spendByCategory[$0.name] ?? 0 }.reduce(0, +)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("\(Money.format(used)) of \(Money.format(budget)) budget").font(.subheadline.weight(.semibold))
                            ProgressView(value: min(used / max(budget, 1), 1))
                                .tint(used > budget ? .red : used > budget * 0.8 ? .orange : .accentColor)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
        }
        .buttonStyle(.plain)
    }
}
