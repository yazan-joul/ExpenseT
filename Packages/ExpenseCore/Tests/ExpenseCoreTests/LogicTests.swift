import Foundation
import Testing
@testable import ExpenseCore

struct ParsingHelperTests {
    @Test func excelSerialDates() {
        // Excel serial 46027 is 05/01/2026.
        #expect(LocalDate(excelSerial: 46027) == LocalDate(year: 2026, month: 1, day: 5))
        #expect(LocalDate(excelSerial: 45658) == LocalDate(year: 2025, month: 1, day: 1))
    }

    @Test func textDates() {
        #expect(ParseHelpers.date("30-01-2025") == LocalDate(year: 2025, month: 1, day: 30))
        #expect(ParseHelpers.date("05/01/2026") == LocalDate(year: 2026, month: 1, day: 5))
        #expect(ParseHelpers.date("2025-03-04") == LocalDate(year: 2025, month: 3, day: 4))
        #expect(ParseHelpers.date("07.08.25") == LocalDate(year: 2025, month: 8, day: 7))
        #expect(ParseHelpers.date("nonsense") == nil)
    }

    @Test func amounts() {
        #expect(ParseHelpers.decimal("1234.56₪") == Decimal(string: "1234.56"))
        #expect(ParseHelpers.decimal("1,234.5") == Decimal(string: "1234.5"))
        #expect(ParseHelpers.decimal("-19.8") == Decimal(string: "-19.8"))
        #expect(ParseHelpers.decimal("19.8-") == Decimal(string: "-19.8"))
        #expect(ParseHelpers.decimal("19.800000000000001") == Decimal(string: "19.8"))
        #expect(ParseHelpers.decimal("") == nil)
    }

    @Test func merchantNormalization() {
        #expect(MerchantNormalizer.displayName("APPLE.COM/BILL         ITUNES.COM    IE") == "APPLE.COM/BILL")
        #expect(MerchantNormalizer.displayName("STEAMGAMES.COM 1234567 000-0000000   US") == "STEAMGAMES.COM")
        #expect(MerchantNormalizer.key("מש - קר בע\"מ") == MerchantNormalizer.key("מש - קר בעמ"))
        #expect(MerchantNormalizer.key("חנות בע\"מ-צפון") == MerchantNormalizer.key("חנות בעמ-צפון"))
    }

    @Test func csvParserHandlesQuotes() {
        let rows = CSV.parse("a,b,c\n\"x, y\",\"he said \"\"hi\"\"\",3\r\n")
        #expect(rows.count == 2)
        #expect(rows[1] == ["x, y", "he said \"hi\"", "3"])
    }
}

struct PipelineTests {
    let card = AccountRef(kind: .creditCard, identifier: "1111", suggestedName: "Max")

    @Test func shortcutEntryMatchesImportedLine() {
        let pending = [
            ImportPipeline.PendingEntry(id: "a", accountKey: "max", date: LocalDate(year: 2025, month: 5, day: 10), amount: -42),
            ImportPipeline.PendingEntry(id: "b", accountKey: "max", date: LocalDate(year: 2025, month: 5, day: 30), amount: -42),
            ImportPipeline.PendingEntry(id: "c", accountKey: "cash", date: LocalDate(year: 2025, month: 5, day: 11), amount: -42),
        ]
        let m = ImportPipeline.matchPending(accountKey: "max", date: LocalDate(year: 2025, month: 5, day: 12),
                                            amount: Decimal(string: "-42.50")!, among: pending, excluding: [])
        #expect(m?.id == "a")
        let none = ImportPipeline.matchPending(accountKey: "max", date: LocalDate(year: 2025, month: 5, day: 12),
                                               amount: -42, among: pending, excluding: ["a"])
        #expect(none == nil)
    }

    @Test func transfersAndSavingsAreNeverSpending() {
        #expect(Categorizer.categorize(description: "חיוב לכרטיס ויזה 1111", issuerCategory: nil, amount: -500, kind: .transfer, rules: []).category == "Transfers")
        let txns = [
            InsightTxn(id: "1", date: LocalDate(year: 2025, month: 6, day: 1), amount: -1000, category: "Savings", merchant: "Jamiya", kind: .savings),
            InsightTxn(id: "2", date: LocalDate(year: 2025, month: 6, day: 2), amount: -500, category: "Transfers", merchant: "Max", kind: .transfer),
            InsightTxn(id: "3", date: LocalDate(year: 2025, month: 6, day: 3), amount: -80, category: "Groceries", merchant: "Shufersal", kind: .expense),
            InsightTxn(id: "4", date: LocalDate(year: 2025, month: 6, day: 4), amount: 20, category: "Groceries", merchant: "Shufersal", kind: .expense),
            InsightTxn(id: "5", date: LocalDate(year: 2025, month: 6, day: 5), amount: 9000, category: "Savings", merchant: "Jamiya payout", kind: .savings),
        ]
        #expect(Insights.monthlySpend(txns)[MonthKey(year: 2025, month: 6)] == 60)
        #expect(Insights.monthlyIncome(txns)[MonthKey(year: 2025, month: 6)] == nil)
    }

    @Test func userRulesBeatDictionary() {
        let rules = [MerchantRuleSpec(pattern: "aliexpress", category: "Gifts & Donations")]
        let c = Categorizer.categorize(description: "aliexpress", issuerCategory: nil, amount: -10, kind: .expense, rules: rules)
        #expect(c.category == "Gifts & Donations")
        #expect(c.source == .rule)
    }
}

struct BankCSVTests {
    @Test func bankCSVKeepsSignsAndDetectsTransfers() throws {
        let csv = """
        Date,Description,Amount
        05/01/2026,משכורת,5000
        02/01/2026,חיוב לכרטיס ויזה 1111,-100.50
        01/01/2026,משיכת מזומן ללא כרטיס,-300
        01/01/2026,העברה לחנות,-450
        """
        let s = try GenericCSVParser.parse(csv)
        let bank = AccountRef(kind: .bank, identifier: "0000000000", suggestedName: "Discount")
        #expect(s.flipSignsForBank)
        let rows = BankLineClassifier.reinterpretAsBank(s.transactions, account: bank, flipSigns: s.flipSignsForBank)
        #expect(rows[0].amount == 5000 && rows[0].kind == .income)
        #expect(rows[1].amount == Decimal(string: "-100.50") && rows[1].kind == .transfer && rows[1].transferToCardLast4 == "1111")
        #expect(rows[2].kind == .transfer && rows[2].isCashWithdrawal)
        #expect(rows[3].amount == -450 && rows[3].kind == .expense)
    }

    @Test func debitCreditColumns() throws {
        let csv = """
        תאריך,תיאור,חובה,זכות
        05/01/2026,משכורת,,7000
        06/01/2026,שופרסל,250,
        """
        let s = try GenericCSVParser.parse(csv)
        // Debit/credit columns already give natural signs: credit = money in, debit = money out.
        #expect(s.transactions[0].amount == 7000)
        #expect(s.transactions[1].amount == -250)
        #expect(!s.flipSignsForBank)
        let bank = BankLineClassifier.reinterpretAsBank(s.transactions, account: AccountRef(kind: .bank, identifier: nil, suggestedName: "B"), flipSigns: s.flipSignsForBank)
        #expect(bank[0].amount == 7000 && bank[0].kind == .income)
        #expect(bank[1].amount == -250 && bank[1].kind == .expense)
    }
}

struct InsightTests {
    @Test func periodSummaryTotals() {
        let txns = [
            InsightTxn(id: "1", date: LocalDate(year: 2025, month: 11, day: 3), amount: -100, category: "Groceries", merchant: "A", kind: .expense),
            InsightTxn(id: "2", date: LocalDate(year: 2025, month: 12, day: 3), amount: -50, category: "Transport", merchant: "B", kind: .expense),
            InsightTxn(id: "3", date: LocalDate(year: 2025, month: 12, day: 4), amount: 10, category: "Transport", merchant: "B", kind: .expense),
            InsightTxn(id: "4", date: LocalDate(year: 2025, month: 12, day: 10), amount: 6000, category: "Salary & Income", merchant: "Uni", kind: .income),
            InsightTxn(id: "5", date: LocalDate(year: 2025, month: 12, day: 11), amount: -1000, category: "Savings", merchant: "Jamiya", kind: .savings),
            InsightTxn(id: "6", date: LocalDate(year: 2025, month: 12, day: 12), amount: -500, category: "Transfers", merchant: "Max", kind: .transfer),
            InsightTxn(id: "7", date: LocalDate(year: 2026, month: 1, day: 2), amount: -999, category: "Groceries", merchant: "A", kind: .expense),
        ]
        let s = Insights.summary(txns, from: LocalDate(year: 2025, month: 11, day: 1), to: LocalDate(year: 2025, month: 12, day: 31))
        #expect(s.spent == 140)
        #expect(s.received == 6000)
        #expect(s.net == 5860)
        #expect(s.spendByCategory == ["Groceries": 100, "Transport": 40])
        #expect(s.months.map(\.month) == [MonthKey(year: 2025, month: 11), MonthKey(year: 2025, month: 12)])
        #expect(s.months[1].received == 6000)
    }

    func txn(_ id: Int, _ y: Int, _ m: Int, _ d: Int, _ amount: Double, _ cat: String, _ merchant: String = "M") -> InsightTxn {
        InsightTxn(id: "\(id)", date: LocalDate(year: y, month: m, day: d), amount: Decimal(-amount), category: cat, merchant: merchant, kind: .expense)
    }

    @Test func trendAlertFiresWhenLastTwoMonthsUpMoreThan20Percent() {
        var txns: [InsightTxn] = []
        var id = 0
        // Baseline Jun–Aug: 500/month restaurants, 300 groceries.
        for m in 6...8 { id += 1; txns.append(txn(id, 2025, m, 10, 500, "Restaurants & Cafés")); id += 1; txns.append(txn(id, 2025, m, 11, 300, "Groceries")) }
        // Recent Sep–Oct: restaurants 700 (+40%), groceries 320 (+7%).
        for m in 9...10 { id += 1; txns.append(txn(id, 2025, m, 10, 700, "Restaurants & Cafés")); id += 1; txns.append(txn(id, 2025, m, 11, 320, "Groceries")) }
        let ref = Insights.referenceMonth(txns, today: LocalDate(year: 2025, month: 11, day: 20))
        #expect(ref == MonthKey(year: 2025, month: 10))
        let alerts = Insights.categoryTrendAlerts(txns, reference: ref!)
        #expect(alerts.map(\.category) == ["Restaurants & Cafés"])
        #expect(abs(alerts[0].changeRatio - 0.4) < 0.001)
        let overall = Insights.overallTrend(txns, reference: ref!)!
        #expect(overall.recentMonthlyAverage == 1020)
        #expect(overall.baselineMonthlyAverage == 800)
    }

    @Test func referenceMonthSkipsPartialMonthOfStaleData() {
        let t = [txn(1, 2026, 1, 5, 10, "X"), txn(2, 2025, 12, 20, 10, "X")]
        #expect(Insights.referenceMonth(t, today: LocalDate(year: 2026, month: 11, day: 20)) == MonthKey(year: 2025, month: 12))
        let t2 = [txn(1, 2026, 1, 28, 10, "X")]
        #expect(Insights.referenceMonth(t2, today: LocalDate(year: 2026, month: 11, day: 20)) == MonthKey(year: 2026, month: 1))
    }

    @Test func recurringDetectsMonthlySubscription() {
        var txns: [InsightTxn] = []
        for (i, m) in (1...6).enumerated() { txns.append(txn(i, 2025, m, 13, 3.9, "Subscriptions & Digital", "APPLE.COM/BILL")) }
        txns.append(txn(100, 2025, 3, 5, 120, "Groceries", "Shufersal"))
        let r = Insights.recurring(txns)
        #expect(r.count == 1)
        #expect(r.first?.merchant == "APPLE.COM/BILL")
        #expect(r.first?.nextExpected.month == 7)
    }

    @Test func anomalyFlagsUnusuallyLargePurchase() {
        var txns: [InsightTxn] = []
        for i in 0..<5 { txns.append(txn(i, 2025, 1 + i, 3, 60, "Groceries", "Shufersal")) }
        txns.append(txn(99, 2025, 7, 1, 450, "Groceries", "Shufersal"))
        let a = Insights.anomalies(txns, since: LocalDate(year: 2025, month: 6, day: 1))
        #expect(a.map(\.txnID) == ["99"])
    }

    @Test func claudeResponseParsingKeepsOnlyAllowedCategories() throws {
        let json = """
        {"stop_reason":"end_turn","content":[{"type":"text","text":"{\\"results\\":[{\\"merchant\\":\\"SC\\",\\"category\\":\\"Other\\"},{\\"merchant\\":\\"X\\",\\"category\\":\\"Made Up\\"}]}"}]}
        """
        let r = try ClaudeCategorizer.parseResponse(Data(json.utf8), merchants: ["SC", "X"], categories: ["Other", "Groceries"])
        #expect(r == ["SC": "Other"])
        let body = try ClaudeCategorizer(apiKey: "k").makeRequestBody(["SC"], categories: ["Other"])
        let obj = try JSONSerialization.jsonObject(with: body) as! [String: Any]
        #expect(obj["model"] as? String == "claude-haiku-5-5")
        let text = String(decoding: body, as: UTF8.self)
        #expect(!text.contains("amount"))
    }
}

struct CashLedgerTests {
    let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Jerusalem")!
        return c
    }()
    func at(_ d: Int, _ h: Int) -> Date {
        cal.date(from: DateComponents(year: 2026, month: 11, day: d, hour: h))!
    }
    func day(_ d: Int) -> LocalDate { LocalDate(year: 2026, month: 11, day: d) }

    @Test func expectedUsesTimingRule() {
        let countedAt = at(20, 18) // Friday 18:00, counted ₪500
        let entries = [
            // ATM the same day: already in the wallet when counted
            CashEntry(amount: 300, date: day(20), createdAt: at(22, 9), kind: .transfer, isImported: true),
            // ATM the next day: adds
            CashEntry(amount: 200, date: day(21), createdAt: at(23, 9), kind: .transfer, isImported: true),
            // Coffee logged before the count, same day: already gone
            CashEntry(amount: -12, date: day(20), createdAt: at(20, 10), kind: .expense, isImported: false),
            // Falafel logged after the count, same day: subtracts
            CashEntry(amount: -25, date: day(20), createdAt: at(20, 21), kind: .expense, isImported: false),
            // Logged on Sunday for Thursday: was already gone at the count
            CashEntry(amount: -40, date: day(19), createdAt: at(22, 12), kind: .expense, isImported: false),
            // Saturday purchase: subtracts
            CashEntry(amount: -60, date: day(21), createdAt: at(21, 13), kind: .expense, isImported: false),
        ]
        let included = entries.filter { CashLedger.isAfterCount($0, countedAt: countedAt, calendar: cal) }.map(\.amount)
        #expect(included == [200, -25, -60])
        let e = CashLedger.expected(count: 500, countedAt: countedAt, entries: entries, calendar: cal)
        #expect(e == 615)
    }

    @Test func gapActions() {
        #expect(CashLedger.gap(expected: 800, counted: 500) == .shortfall(300))
        #expect(CashLedger.gap(expected: 800, counted: 950) == .surplus(150))
        #expect(CashLedger.gap(expected: 800, counted: Decimal(string: "800.5")!) == .match)
    }

    @Test func monthFlowCountsAtmAndLoggedSpending() {
        let entries = [
            CashEntry(amount: 2000, date: day(3), createdAt: at(4, 9), kind: .transfer, isImported: true),
            CashEntry(amount: -500, date: day(5), createdAt: at(5, 9), kind: .expense, isImported: false),
            CashEntry(amount: -150, date: day(9), createdAt: at(9, 9), kind: .expense, isImported: false),
            CashEntry(amount: -1000, date: day(10), createdAt: at(10, 9), kind: .savings, isImported: false), // jamiya
            CashEntry(amount: 1000, date: LocalDate(year: 2026, month: 10, day: 30), createdAt: at(1, 9), kind: .transfer, isImported: true),
        ]
        let f = CashLedger.monthFlow(entries, month: MonthKey(year: 2026, month: 11))
        #expect(f.cashIn == 2000)
        #expect(f.spent == 650)
        #expect(f.otherOut == 1000) // the Jamiya contribution is accounted for, not "not logged"
        #expect(f.notLogged == 350)
    }
}

struct BalanceCheckTests {
    let acct = AccountRef(kind: .bank, identifier: "1", suggestedName: "B")
    func row(_ d: Int, _ amount: Decimal, _ bal: Decimal, _ desc: String = "x") -> ParsedTransaction {
        ParsedTransaction(account: acct, date: LocalDate(year: 2026, month: 1, day: d), amount: amount, rawDescription: desc, balanceAfter: bal)
    }

    @Test func chainAcceptsEitherOrder() {
        let oldestFirst = [row(1, -100, 900), row(2, 50, 950), row(3, -200, 750)]
        #expect(BalanceCheck.chain(oldestFirst).isEmpty)
        #expect(BalanceCheck.chain(Array(oldestFirst.reversed())).isEmpty)
    }

    @Test func chainFindsMissingLine() {
        // A ₪30 line is missing between day 2 and day 3.
        let rows = [row(1, -100, 900), row(2, 50, 950), row(3, -200, 720, "rent")]
        let b = BalanceCheck.chain(rows)
        #expect(b.count == 1)
        #expect(b.first?.description == "rent")
        #expect(b.first?.difference == -30)
    }

    @Test func continuityFindsGapBetweenFiles() {
        let rows = [row(10, -100, 900), row(12, 50, 950)]
        // Last statement said ₪1,000 on Jan 5; the new file covers Jan 10–12 and ends at ₪950 → consistent.
        #expect(BalanceCheck.continuity(previousBalance: 1000, previousDate: LocalDate(year: 2026, month: 1, day: 5),
                                        rows: rows, statementBalance: 950, statementDate: LocalDate(year: 2026, month: 1, day: 12)) == nil)
        // If the last statement said ₪1,300, ₪300 of spending between Jan 5 and Jan 10 isn't in any file.
        #expect(BalanceCheck.continuity(previousBalance: 1300, previousDate: LocalDate(year: 2026, month: 1, day: 5),
                                        rows: rows, statementBalance: 950, statementDate: LocalDate(year: 2026, month: 1, day: 12)) == -300)
        // Older file than what we know: not checked.
        #expect(BalanceCheck.continuity(previousBalance: 5, previousDate: LocalDate(year: 2026, month: 2, day: 1),
                                        rows: rows, statementBalance: 950, statementDate: LocalDate(year: 2026, month: 1, day: 12)) == nil)
    }
}
