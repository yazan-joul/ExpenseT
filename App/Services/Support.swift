import Foundation
import Security
import SwiftUI
import SwiftData
import ExpenseCore

// MARK: - Keychain (Claude API key)

enum Keychain {
    private static let service = "ExpenseT.ClaudeAPIKey"

    static var apiKey: String? {
        get {
            let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
            return String(data: d, encoding: .utf8)
        }
        set {
            let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
            SecItemDelete(base as CFDictionary)
            guard let v = newValue?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return }
            var add = base
            add[kSecValueData as String] = Data(v.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}

// MARK: - Formatting

enum Money {
    private static let whole: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.maximumFractionDigits = 0
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    private static let cents: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.minimumFractionDigits = 2
        f.maximumFractionDigits = 2
        f.locale = Locale(identifier: "en_US")
        return f
    }()

    static func format(_ value: Double, cents showCents: Bool = false, signed: Bool = false) -> String {
        let f = showCents ? cents : whole
        let body = f.string(from: NSNumber(value: abs(value))) ?? "\(abs(value))"
        let sign = value < -0.004 ? "−" : (signed && value > 0.004 ? "+" : "")
        return "\(sign)₪\(body)"
    }

    static func format(_ value: Decimal, cents showCents: Bool = true, signed: Bool = false) -> String {
        format(NSDecimalNumber(decimal: value).doubleValue, cents: showCents, signed: signed)
    }

    static func parse(_ text: String) -> Decimal? {
        let cleaned = text.replacingOccurrences(of: ",", with: ".").filter { "0123456789.".contains($0) }
        guard let d = Decimal(string: cleaned, locale: Locale(identifier: "en_US_POSIX")), d > 0 else { return nil }
        return d
    }
}

extension Decimal {
    var double: Double { NSDecimalNumber(decimal: self).doubleValue }
}

extension Color {
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

extension MonthKey {
    var dateInterval: (start: Date, end: Date) {
        let start = firstDay.date()
        let end = adding(months: 1).firstDay.date()
        return (Calendar.current.startOfDay(for: start), Calendar.current.startOfDay(for: end))
    }
}

/// Category metadata lookup used by many views.
struct CategoryStyle {
    let symbol: String
    let color: Color

    @MainActor static func lookup(_ name: String, in categories: [Category]) -> CategoryStyle {
        if let c = categories.first(where: { $0.name == name }) { return CategoryStyle(symbol: c.symbol, color: Color(hex: c.colorHex)) }
        if let d = DefaultCategories.all.first(where: { $0.name == name }) { return CategoryStyle(symbol: d.symbol, color: Color(hex: d.colorHex)) }
        return CategoryStyle(symbol: "tag", color: .gray)
    }
}

// MARK: - Backup / export

struct BackupFile: Codable {
    struct A: Codable { var id: UUID; var name: String; var kind: String; var identifier: String?; var isClosed: Bool; var sortOrder: Int }
    struct T: Codable {
        var id: UUID; var accountID: UUID?; var date: Date; var chargeDate: Date?; var amount: Decimal
        var originalAmount: Decimal?; var originalCurrency: String?; var rawDescription: String; var merchant: String
        var category: String; var kind: String; var source: String; var installment: String?; var issuerCategory: String?
        var importHash: String?; var notes: String?; var needsReview: Bool
    }
    struct C: Codable { var name: String; var symbol: String; var colorHex: String; var monthlyBudget: Double?; var isIncome: Bool; var sortOrder: Int }
    struct R: Codable { var pattern: String; var category: String; var kind: String?; var origin: String }
    struct S: Codable { var accountID: UUID?; var date: Date; var balance: Decimal; var note: String? }
    struct J: Codable { var name: String; var monthlyAmount: Decimal; var startMonth: Date; var months: Int; var payoutMonthNumber: Int; var payoutAmount: Decimal; var paidMonths: [Int]; var payoutReceived: Bool }

    var version = 1
    var exportedAt = Date()
    var accounts: [A]
    var transactions: [T]
    var categories: [C]
    var rules: [R]
    var snapshots: [S]
    var jamiyas: [J]
}

@MainActor
enum Backup {
    static func makeJSON(ctx: ModelContext = Store.context) throws -> Data {
        let accounts = Store.accounts(ctx)
        let txns = (try? ctx.fetch(FetchDescriptor<Txn>())) ?? []
        let rules = (try? ctx.fetch(FetchDescriptor<MerchantRule>())) ?? []
        let snaps = (try? ctx.fetch(FetchDescriptor<BalanceSnapshot>())) ?? []
        let jams = (try? ctx.fetch(FetchDescriptor<Jamiya>())) ?? []
        let file = BackupFile(
            accounts: accounts.map { .init(id: $0.id, name: $0.name, kind: $0.kindRaw, identifier: $0.identifier, isClosed: $0.isClosed, sortOrder: $0.sortOrder) },
            transactions: txns.map { .init(id: $0.id, accountID: $0.account?.id, date: $0.date, chargeDate: $0.chargeDate, amount: $0.amount,
                                           originalAmount: $0.originalAmount, originalCurrency: $0.originalCurrency, rawDescription: $0.rawDescription,
                                           merchant: $0.merchant, category: $0.categoryName, kind: $0.kindRaw, source: $0.sourceRaw,
                                           installment: $0.installment, issuerCategory: $0.issuerCategory, importHash: $0.importHash,
                                           notes: $0.notes, needsReview: $0.needsReview) },
            categories: Store.categories(ctx).map { .init(name: $0.name, symbol: $0.symbol, colorHex: $0.colorHex, monthlyBudget: $0.monthlyBudget, isIncome: $0.isIncome, sortOrder: $0.sortOrder) },
            rules: rules.map { .init(pattern: $0.pattern, category: $0.categoryName, kind: $0.kindRaw, origin: $0.origin) },
            snapshots: snaps.map { .init(accountID: $0.account?.id, date: $0.date, balance: $0.balance, note: $0.note) },
            jamiyas: jams.map { .init(name: $0.name, monthlyAmount: $0.monthlyAmount, startMonth: $0.startMonth, months: $0.months,
                                      payoutMonthNumber: $0.payoutMonthNumber, payoutAmount: $0.payoutAmount, paidMonths: $0.paidMonths, payoutReceived: $0.payoutReceived) })
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(file)
    }

    /// Replaces all data with the backup's contents.
    static func restore(_ data: Data, ctx: ModelContext = Store.context) throws -> Int {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let file = try dec.decode(BackupFile.self, from: data)
        try? ctx.delete(model: Txn.self)
        try? ctx.delete(model: BalanceSnapshot.self)
        try? ctx.delete(model: MerchantRule.self)
        try? ctx.delete(model: Jamiya.self)
        try? ctx.delete(model: Account.self)
        try? ctx.delete(model: Category.self)
        var accountByID: [UUID: Account] = [:]
        for a in file.accounts {
            let acct = Account(name: a.name, kind: AccountKind(rawValue: a.kind) ?? .cash, identifier: a.identifier, isClosed: a.isClosed, sortOrder: a.sortOrder)
            acct.id = a.id
            ctx.insert(acct)
            accountByID[a.id] = acct
        }
        for c in file.categories {
            let cat = Category(name: c.name, symbol: c.symbol, colorHex: c.colorHex, isIncome: c.isIncome, sortOrder: c.sortOrder)
            cat.monthlyBudget = c.monthlyBudget
            ctx.insert(cat)
        }
        for t in file.transactions {
            let txn = Txn(account: t.accountID.flatMap { accountByID[$0] }, date: t.date, amount: t.amount, rawDescription: t.rawDescription,
                          merchant: t.merchant, category: t.category, kind: TxnKind(rawValue: t.kind) ?? .expense,
                          source: TxnSource(rawValue: t.source) ?? .manual)
            txn.id = t.id
            txn.chargeDate = t.chargeDate
            txn.originalAmount = t.originalAmount
            txn.originalCurrency = t.originalCurrency
            txn.installment = t.installment
            txn.issuerCategory = t.issuerCategory
            txn.importHash = t.importHash
            txn.notes = t.notes
            txn.needsReview = t.needsReview
            ctx.insert(txn)
        }
        for r in file.rules {
            ctx.insert(MerchantRule(pattern: r.pattern, categoryName: r.category, kind: r.kind.flatMap(TxnKind.init(rawValue:)), origin: r.origin))
        }
        for s in file.snapshots {
            if let a = s.accountID.flatMap({ accountByID[$0] }) { ctx.insert(BalanceSnapshot(account: a, date: s.date, balance: s.balance, note: s.note)) }
        }
        for j in file.jamiyas {
            let jam = Jamiya(name: j.name, monthlyAmount: j.monthlyAmount, startMonth: j.startMonth, months: j.months,
                             payoutMonthNumber: j.payoutMonthNumber, payoutAmount: j.payoutAmount)
            jam.paidMonths = j.paidMonths
            jam.payoutReceived = j.payoutReceived
            ctx.insert(jam)
        }
        try ctx.save()
        Store.seedIfNeeded(ctx)
        return file.transactions.count
    }

    static func makeCSV(ctx: ModelContext = Store.context) -> String {
        let txns = ((try? ctx.fetch(FetchDescriptor<Txn>(sortBy: [SortDescriptor(\.date, order: .reverse)]))) ?? [])
        func esc(_ s: String) -> String { s.contains(where: { ",\"\n".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s }
        var lines = ["Date,Account,Merchant,Description,Category,Kind,Amount,Original amount,Currency,Notes"]
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        for t in txns {
            lines.append([df.string(from: t.date), esc(t.account?.name ?? ""), esc(t.merchant), esc(t.rawDescription), esc(t.categoryName),
                          t.kindRaw, "\(t.amount)", t.originalAmount.map { "\($0)" } ?? "", t.originalCurrency ?? "", esc(t.notes ?? "")].joined(separator: ","))
        }
        return lines.joined(separator: "\n")
    }

    static func writeTemp(_ data: Data, name: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }
}
