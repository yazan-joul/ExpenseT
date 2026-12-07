import SwiftUI
import SwiftData
import Charts
import ExpenseCore

// MARK: - Period

enum PeriodPreset: String, CaseIterable, Identifiable {
    case thisMonth = "This month"
    case lastMonth = "Last month"
    case last3 = "3 months"
    case last6 = "6 months"
    case thisYear = "This year"
    case last12 = "12 months"
    case all = "All time"
    case custom = "Custom"
    var id: String { rawValue }
}

struct Period: Equatable {
    var preset: PeriodPreset = .thisMonth
    var customStart = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
    var customEnd = Date()

    /// Inclusive range. `earliest` bounds "All time".
    func range(today: LocalDate = LocalDate(Date()), earliest: LocalDate?) -> (LocalDate, LocalDate) {
        let m = today.monthKey
        let endOfMonth = m.adding(months: 1).firstDay.adding(days: -1)
        switch preset {
        case .thisMonth: return (m.firstDay, endOfMonth)
        case .lastMonth: return (m.adding(months: -1).firstDay, m.firstDay.adding(days: -1))
        case .last3: return (m.adding(months: -2).firstDay, endOfMonth)
        case .last6: return (m.adding(months: -5).firstDay, endOfMonth)
        case .last12: return (m.adding(months: -11).firstDay, endOfMonth)
        case .thisYear: return (LocalDate(year: today.year, month: 1, day: 1), LocalDate(year: today.year, month: 12, day: 31))
        case .all: return (earliest ?? m.firstDay, today)
        case .custom:
            let a = LocalDate(customStart), b = LocalDate(customEnd)
            return (min(a, b), max(a, b))
        }
    }

    func label(earliest: LocalDate?) -> String {
        let (a, b) = range(earliest: earliest)
        if preset == .thisMonth || preset == .lastMonth { return a.monthKey.longName }
        let f = Date.FormatStyle().day().month(.abbreviated).year(.twoDigits)
        return "\(a.date().formatted(f)) – \(b.date().formatted(f))"
    }
}

struct PeriodPicker: View {
    @Binding var period: Period
    var presets: [PeriodPreset] = PeriodPreset.allCases
    @State private var showCustom = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(presets) { p in
                    Button {
                        if p == .custom { showCustom = true }
                        period.preset = p
                    } label: {
                        Text(p.rawValue)
                            .font(.subheadline.weight(period.preset == p ? .semibold : .regular))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(period.preset == p ? AnyShapeStyle(Color.accentColor.gradient) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
                            .foregroundStyle(period.preset == p ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)
        }
        .sheet(isPresented: $showCustom) {
            NavigationStack {
                Form {
                    DatePicker("From", selection: $period.customStart, displayedComponents: .date)
                    DatePicker("To", selection: $period.customEnd, displayedComponents: .date)
                }
                .navigationTitle("Custom period")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showCustom = false } } }
            }
            .presentationDetents([.medium])
        }
    }
}

// MARK: - Reports

struct ReportsView: View {
    @Environment(\.categoryStyles) private var styles
    @Query(sort: \Txn.date, order: .reverse) private var txns: [Txn]
    @Query(sort: \Category.sortOrder) private var categories: [Category]
    @State private var period = Period()
    @State private var section: Section = .summary

    enum Section: String, CaseIterable, Identifiable {
        case summary = "Summary", categories = "Categories", trends = "Trends", merchants = "Merchants"
        var id: String { rawValue }
    }

    private var data: [InsightTxn] { txns.filter { $0.account?.kind.isSpendingAccount ?? true }.map(\.insight) }
    private var earliest: LocalDate? { txns.last?.localDate }
    private var latest: LocalDate? { txns.first?.localDate }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    PeriodPicker(period: $period)
                        .padding(.horizontal, -16)
                    Picker("Section", selection: $section) {
                        ForEach(Section.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)

                    let (start, end) = period.range(earliest: earliest)
                    let summary = Insights.summary(data, from: start, to: end)
                    if summary.transactionCount == 0 && section != .trends {
                        noData
                    } else {
                        switch section {
                        case .summary: summaryView(summary)
                        case .categories: categoriesView(summary)
                        case .trends: trendsView
                        case .merchants: merchantsView(start: start, end: end)
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 30)
            }
            .screenBackground()
            .navigationTitle("Reports")
            .toolbar { MainToolbar() }
            .onAppear(perform: jumpToDataIfEmpty)
        }
    }

    /// If you're behind on imports, start on the latest month that has data instead of an empty screen.
    private func jumpToDataIfEmpty() {
        guard period.preset == .thisMonth, let latest, latest.monthKey < MonthKey(Date()) else { return }
        period.preset = .custom
        period.customStart = latest.monthKey.adding(months: -2).firstDay.date()
        period.customEnd = latest.date()
    }

    private var noData: some View {
        Card {
            Label("Nothing in this period", systemImage: "calendar.badge.exclamationmark").font(.headline)
            if let latest {
                Text("Your latest transaction is from \(latest.date().formatted(date: .abbreviated, time: .omitted)).")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Show the last 3 months of data") {
                    period.customStart = latest.monthKey.adding(months: -2).firstDay.date()
                    period.customEnd = latest.date()
                    period.preset = .custom
                }
                .buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            }
        }
    }

    // MARK: Summary

    @ViewBuilder private func summaryView(_ s: PeriodSummary) -> some View {
        Card {
            SectionLabel(title: period.label(earliest: earliest), trailing: "\(s.days) days")
            HStack(spacing: 10) {
                bigStat("Spent", s.spent, color: .primary)
                bigStat("Received", s.received, color: .green)
            }
            HStack(spacing: 10) {
                StatPill(label: s.net >= 0 ? "Saved" : "Overspent", value: Money.format(abs(s.net)),
                         color: s.net >= 0 ? .teal : .red, symbol: s.net >= 0 ? "leaf" : "exclamationmark")
                StatPill(label: "Savings rate", value: s.savingsRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "—", symbol: "percent")
                StatPill(label: "Per day", value: Money.format(s.dailyAverageSpend), symbol: "calendar")
            }
        }

        if s.months.count > 1 {
            Card {
                SectionLabel(title: "Money in vs out")
                Chart {
                    ForEach(s.months) { m in
                        BarMark(x: .value("Month", m.month.shortName), y: .value("₪", m.received))
                            .foregroundStyle(by: .value("Type", "Received"))
                            .position(by: .value("Type", "Received"))
                            .cornerRadius(5)
                        BarMark(x: .value("Month", m.month.shortName), y: .value("₪", m.spent))
                            .foregroundStyle(by: .value("Type", "Spent"))
                            .position(by: .value("Type", "Spent"))
                            .cornerRadius(5)
                    }
                }
                .chartForegroundStyleScale(["Received": Color.green.gradient, "Spent": Color.accentColor.gradient])
                .chartLegend(position: .top, alignment: .leading)
                .frame(height: 210)
            }
        }

        if !s.incomeByCategory.isEmpty {
            Card {
                SectionLabel(title: "Money in")
                ForEach(s.incomeByCategory.sorted { $0.value > $1.value }, id: \.key) { name, value in
                    HStack(spacing: 12) {
                        CategoryIcon(name: name, size: 30)
                        Text(name).font(.subheadline)
                        Spacer()
                        Text(Money.format(value)).font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(.green)
                    }
                }
            }
        }
    }

    private func bigStat(_ label: String, _ value: Double, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(Money.format(value)).font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(color).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Categories

    @ViewBuilder private func categoriesView(_ s: PeriodSummary) -> some View {
        let sorted = s.spendByCategory.sorted { $0.value > $1.value }
        Card {
            SectionLabel(title: "Where it went", trailing: period.label(earliest: earliest))
            CategoryDonut(slices: DonutData.slices(s.spendByCategory, styles: styles, limit: 6), size: 150)
        }
        Card {
            SectionLabel(title: "All categories")
            ForEach(sorted, id: \.key) { name, value in
                NavigationLink {
                    CategoryTransactionsView(category: name, range: period.range(earliest: earliest))
                } label: {
                    HStack(spacing: 12) {
                        CategoryIcon(name: name, size: 34)
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(name).font(.subheadline.weight(.medium)).lineLimit(1)
                                Spacer()
                                Text(Money.format(value)).font(.subheadline.monospacedDigit().weight(.semibold))
                            }
                            GeometryReader { g in
                                Capsule().fill((styles[name] ?? CategoryStyle.lookup(name, in: categories)).color.gradient)
                                    .frame(width: max(4, g.size.width * value / max(sorted.first?.value ?? 1, 1)), height: 6)
                            }
                            .frame(height: 6)
                        }
                        Text("\(Int((value / max(s.spent, 1) * 100).rounded()))%")
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary).frame(width: 34, alignment: .trailing)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Trends (based on complete months, independent of the period picker)

    @ViewBuilder private var trendsView: some View {
        if let ref = Insights.referenceMonth(data, today: LocalDate(Date())) {
            let alerts = Insights.categoryTrendAlerts(data, reference: ref)
            let overall = Insights.overallTrend(data, reference: ref)
            let anomalies = Insights.anomalies(data, since: ref.adding(months: -2).firstDay)
            let recurring = Insights.recurring(data)

            Card {
                SectionLabel(title: "Last 2 months vs 3 before", trailing: "\(ref.adding(months: -1).shortName)–\(ref.shortName)")
                if let overall { trendRow("All spending", overall.recentMonthlyAverage, overall.baselineMonthlyAverage, bold: true) }
                if alerts.isEmpty {
                    Label("No category is up more than 20%", systemImage: "checkmark.circle.fill").font(.subheadline).foregroundStyle(.green)
                } else {
                    ForEach(alerts) { a in trendRow(a.category, a.recentMonthlyAverage, a.baselineMonthlyAverage) }
                }
            }

            if !recurring.isEmpty {
                Card {
                    SectionLabel(title: "Recurring", trailing: "≈ \(Money.format(recurring.map(\.typicalAmount).reduce(0, +)))/mo")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        ForEach(recurring.prefix(8)) { r in
                            VStack(alignment: .leading, spacing: 6) {
                                CategoryIcon(name: r.category, size: 28)
                                Text(MerchantText.short(r.merchant, max: 18)).font(.caption.weight(.semibold)).lineLimit(1)
                                Text(Money.format(r.typicalAmount, cents: true)).font(.subheadline.monospacedDigit().weight(.bold))
                                Text("next ≈ \(r.nextExpected.date().formatted(.dateTime.day().month(.abbreviated)))")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                    }
                }
            }

            if !anomalies.isEmpty {
                Card {
                    SectionLabel(title: "Unusual purchases")
                    ForEach(anomalies.prefix(6)) { a in
                        HStack(spacing: 12) {
                            Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange).font(.title3)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(MerchantText.short(a.merchant)).font(.subheadline.weight(.medium)).lineLimit(1)
                                Text("\(a.date.date().formatted(.dateTime.day().month(.abbreviated))) · \(a.reason)")
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                            Spacer()
                            Text(Money.format(a.amount)).font(.subheadline.monospacedDigit().weight(.semibold))
                        }
                    }
                }
            }
        } else {
            Card { Text("Trends appear after a few months of transactions.").foregroundStyle(.secondary) }
        }
    }

    private func trendRow(_ name: String, _ recent: Double, _ base: Double, bold: Bool = false) -> some View {
        let pct = base > 0 ? (recent / base - 1) : 0
        return HStack(spacing: 10) {
            if !bold { CategoryIcon(name: name, size: 28) }
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(bold ? .subheadline.weight(.semibold) : .subheadline).lineLimit(1)
                Text("\(Money.format(base)) → \(Money.format(recent)) a month").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            Spacer()
            Text(base > 0 ? "\(pct >= 0 ? "+" : "")\(Int((pct * 100).rounded()))%" : "new")
                .font(.subheadline.weight(.bold).monospacedDigit())
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background((pct > 0.2 || base == 0 ? Color.red : pct < 0 ? .green : .gray).opacity(0.14), in: Capsule())
                .foregroundStyle(pct > 0.2 || base == 0 ? .red : pct < 0 ? .green : .primary)
        }
    }

    // MARK: Merchants

    @ViewBuilder private func merchantsView(start: LocalDate, end: LocalDate) -> some View {
        let inRange = data.filter { $0.date >= start && $0.date <= end }
        let top = Insights.topMerchants(inRange, in: Set(inRange.map(\.date.monthKey)), limit: 15)
        let maxTotal = top.first?.total ?? 1
        Card {
            SectionLabel(title: "Top merchants", trailing: period.label(earliest: earliest))
            ForEach(Array(top.enumerated()), id: \.element.id) { i, m in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 10) {
                        Text("\(i + 1)").font(.caption.weight(.bold).monospacedDigit()).foregroundStyle(.secondary).frame(width: 18)
                        Text(MerchantText.short(m.merchant)).font(.subheadline.weight(.medium)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text("\(m.count)×").font(.caption).foregroundStyle(.secondary)
                        Text(Money.format(m.total)).font(.subheadline.monospacedDigit().weight(.semibold))
                    }
                    Capsule().fill(Color.accentColor.opacity(0.7).gradient)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(height: 5)
                        .scaleEffect(x: m.total / maxTotal, y: 1, anchor: .leading)
                        .padding(.leading, 28)
                }
            }
        }
    }
}

/// Transactions of one category within a date range (drill-down from Reports).
struct CategoryTransactionsView: View {
    let category: String
    let range: (LocalDate, LocalDate)
    @Query(sort: \Txn.date, order: .reverse) private var txns: [Txn]

    var body: some View {
        let items = txns.filter { $0.categoryName == category && $0.localDate >= range.0 && $0.localDate <= range.1 }
        List {
            Section {
                ForEach(items) { t in
                    NavigationLink { TransactionDetailView(txn: t) } label: { TxnRow(txn: t) }
                }
            } header: {
                Text("\(items.count) transactions · \(Money.format(items.filter { $0.kind == .expense }.reduce(Decimal(0)) { $0 + $1.amount }))")
            }
            .listRowBackground(Color.clear.background(.ultraThinMaterial))
        }
        .screenBackground()
        .navigationTitle(category)
    }
}
