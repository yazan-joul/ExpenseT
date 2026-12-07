import Foundation

public enum ImportError: Error, LocalizedError, Equatable {
    case unsupportedFormat(String)
    case noTransactions

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let s): return s
        case .noTransactions: return "No transactions were found in this file."
        }
    }
}

/// Entry point: detect the provider from the file contents and parse it.
public enum StatementParser {
    public static func parse(data: Data, fileName: String) throws -> ParsedStatement {
        let lower = fileName.lowercased()
        if lower.hasSuffix(".numbers") {
            throw ImportError.unsupportedFormat("Apple Numbers files can't be read. In Numbers choose File › Export To › CSV (or Excel) and import that file.")
        }
        if lower.hasSuffix(".pdf") {
            throw ImportError.unsupportedFormat("PDF statements aren't supported. Export transactions as Excel or CSV from the bank/card website.")
        }
        if XLSXReader.isXLSX(data) {
            let sheets = try XLSXReader.read(data)
            if let s = try MaxParser.parse(sheets) { return s }
            if let s = try DiscountParser.parse(sheets) { return s }
            if let s = try CalParser.parse(sheets) { return s }
            throw ImportError.unsupportedFormat("This Excel file isn't a recognized Max, Cal or Discount export.")
        }
        if data.starts(with: [0xD0, 0xCF, 0x11, 0xE0]) {
            throw ImportError.unsupportedFormat("Old .xls files aren't supported. Open it and save as .xlsx or CSV.")
        }
        guard let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .windowsCP1255Hebrew) else {
            throw ImportError.unsupportedFormat("Couldn't read the file's text.")
        }
        if text.lowercased().contains("<table") {
            // Some banks export HTML tables named .xls — treat like a sheet.
            let rows = HTMLTableReader.rows(text)
            let sheets = [Sheet(name: "html", rows: rows)]
            if let s = try DiscountParser.parse(sheets) { return s }
            if let s = try MaxParser.parse(sheets) { return s }
            if let s = try CalParser.parse(sheets) { return s }
        }
        return try GenericCSVParser.parse(text)
    }
}

extension String.Encoding {
    static let windowsCP1255Hebrew = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.windowsHebrew.rawValue)))
}

// MARK: - Max

public enum MaxParser {
    static let dateCol = ["תאריך עסקה"]
    static let merchantCol = ["שם בית העסק", "שם בית עסק"]

    public static func parse(_ sheets: [Sheet]) throws -> ParsedStatement? {
        var txns: [ParsedTransaction] = []
        var checks: [TotalCheck] = []
        var recognized = false

        for sheet in sheets {
            guard let h = ParseHelpers.findHeaderRow(sheet.rows, containing: ["תאריך עסקה", "שם בית העסק", "סכום חיוב"]) else { continue }
            recognized = true
            let header = sheet.rows[h]
            guard let cDate = ParseHelpers.columnIndex(header, dateCol),
                  let cMerchant = ParseHelpers.columnIndex(header, merchantCol),
                  let cAmount = ParseHelpers.columnIndex(header, ["סכום חיוב"]) else { continue }
            let cCategory = ParseHelpers.columnIndex(header, ["קטגוריה"])
            let cLast4 = ParseHelpers.columnIndex(header, ["4 ספרות אחרונות של כרטיס האשראי", "4 ספרות"])
            let cType = ParseHelpers.columnIndex(header, ["סוג עסקה"])
            let cCurrency = ParseHelpers.columnIndex(header, ["מטבע חיוב"])
            let cOrigAmount = ParseHelpers.columnIndex(header, ["סכום עסקה מקורי"])
            let cOrigCurrency = ParseHelpers.columnIndex(header, ["מטבע עסקה מקורי"])
            let cCharge = ParseHelpers.columnIndex(header, ["תאריך חיוב"])
            let cNotes = ParseHelpers.columnIndex(header, ["הערות"])

            var sheetSum = Decimal(0)
            var reported: Decimal?
            var r = h + 1
            while r < sheet.rows.count {
                let first = ParseHelpers.clean(sheet.cell(r, 0))
                if first.contains("סך הכל") || first.contains("סה\"כ") {
                    // Total is either beside the label or on the next row.
                    reported = ParseHelpers.decimal(sheet.cell(r, 1)) ?? ParseHelpers.decimal(sheet.cell(r + 1, 0))
                    break
                }
                defer { r += 1 }
                guard let date = ParseHelpers.date(sheet.cell(r, cDate)),
                      let charged = ParseHelpers.decimal(sheet.cell(r, cAmount)) else { continue }
                let merchant = ParseHelpers.clean(sheet.cell(r, cMerchant))
                let last4 = cLast4.flatMap { ParseHelpers.clean(sheet.cell(r, $0)) }.flatMap { $0.isEmpty ? nil : $0 }
                let type = cType.map { ParseHelpers.clean(sheet.cell(r, $0)) } ?? ""
                let notes = cNotes.map { ParseHelpers.clean(sheet.cell(r, $0)) }.flatMap { $0.isEmpty ? nil : $0 }
                let origCurrency = ParseHelpers.currencyCode(cOrigCurrency.flatMap { sheet.cell(r, $0) })
                let chargeCurrency = ParseHelpers.currencyCode(cCurrency.flatMap { sheet.cell(r, $0) }) ?? "ILS"
                var origAmount = cOrigAmount.flatMap { ParseHelpers.decimal(sheet.cell(r, $0)) }
                if charged < 0, let o = origAmount, o > 0 { origAmount = -o }

                var installment: String?
                if let n = notes, let a = ParseHelpers.firstMatch(#"תשלום\s*(\d+)\s*מתוך\s*(\d+)"#, in: n),
                   let b = ParseHelpers.firstMatch(#"תשלום\s*(\d+)\s*מתוך\s*(\d+)"#, in: n, group: 2) {
                    installment = "\(a)/\(b)"
                } else if type.contains("תשלומים") {
                    installment = "installments"
                }

                sheetSum += charged
                let account = AccountRef(kind: .creditCard, identifier: last4,
                                         suggestedName: last4.map { "Max •\($0)" } ?? "Max")
                txns.append(ParsedTransaction(
                    account: account, date: date,
                    chargeDate: cCharge.flatMap { ParseHelpers.date(sheet.cell(r, $0)) },
                    amount: -charged,
                    originalAmount: (origCurrency != nil && origCurrency != "ILS") ? origAmount.map { -$0 } : nil,
                    originalCurrency: (origCurrency != nil && origCurrency != "ILS") ? origCurrency : (chargeCurrency != "ILS" ? chargeCurrency : nil),
                    rawDescription: merchant,
                    issuerCategory: cCategory.map { ParseHelpers.clean(sheet.cell(r, $0)) }.flatMap { $0.isEmpty ? nil : $0 },
                    installment: installment,
                    notes: notes,
                    kind: .expense))
            }
            if let reported {
                checks.append(TotalCheck(label: sheet.name, reported: reported, computed: sheetSum))
            }
        }
        guard recognized else { return nil }
        guard !txns.isEmpty else { throw ImportError.noTransactions }
        return ParsedStatement(provider: .max, transactions: txns, totalChecks: checks)
    }
}

// MARK: - Discount (עובר ושב)

public enum DiscountParser {
    public static func parse(_ sheets: [Sheet]) throws -> ParsedStatement? {
        for sheet in sheets {
            guard let h = ParseHelpers.findHeaderRow(sheet.rows, containing: ["תאריך", "תיאור התנועה", "זכות/חובה"]) else { continue }
            let header = sheet.rows[h]
            guard let cDate = ParseHelpers.columnIndex(header, ["תאריך"]),
                  let cDesc = ParseHelpers.columnIndex(header, ["תיאור התנועה"]),
                  let cAmount = ParseHelpers.columnIndex(header, ["₪ זכות/חובה", "זכות/חובה"]) else { continue }
            let cValue = ParseHelpers.columnIndex(header, ["יום ערך"])
            let cBalance = ParseHelpers.columnIndex(header, ["₪ יתרה", "יתרה"])
            let cRef = ParseHelpers.columnIndex(header, ["אסמכתה"])
            let cChannel = ParseHelpers.columnIndex(header, ["ערוץ ביצוע"])

            // Account number from the info rows ("חשבון: 0000000000 | name").
            var accountNumber: String?
            for r in 0..<h {
                let text = sheet.rows[r].compactMap { $0 }.joined(separator: " ")
                if let n = ParseHelpers.firstMatch(#"חשבון:?\s*([0-9\-]{5,})"#, in: text) {
                    accountNumber = n.filter(\.isNumber)
                    break
                }
            }
            let shortId = accountNumber.map { String($0.suffix(4)) }
            let account = AccountRef(kind: .bank, identifier: accountNumber,
                                     suggestedName: shortId.map { "Discount •\($0)" } ?? "Discount")

            var txns: [ParsedTransaction] = []
            var latest: (LocalDate, Decimal)?
            for r in (h + 1)..<max(h + 1, sheet.rows.count) {
                guard let date = ParseHelpers.date(sheet.cell(r, cDate)),
                      let amount = ParseHelpers.decimal(sheet.cell(r, cAmount)) else { continue }
                let desc = ParseHelpers.clean(sheet.cell(r, cDesc))
                let balance = cBalance.flatMap { ParseHelpers.decimal(sheet.cell(r, $0)) }
                if let b = balance, latest == nil || date > latest!.0 { latest = (date, b) }

                let line = BankLineClassifier.classify(description: desc, amount: amount)
                let kind = line.kind, cardLast4 = line.cardLast4, cash = line.isCashWithdrawal
                var notes: [String] = []
                if let c = cChannel.map({ ParseHelpers.clean(sheet.cell(r, $0)) }), !c.isEmpty { notes.append(c) }
                if let ref = cRef.map({ ParseHelpers.clean(sheet.cell(r, $0)) }), !ref.isEmpty { notes.append("ref \(ref)") }

                txns.append(ParsedTransaction(
                    account: account, date: date,
                    chargeDate: cValue.flatMap { ParseHelpers.date(sheet.cell(r, $0)) },
                    amount: amount, rawDescription: desc,
                    notes: notes.isEmpty ? nil : notes.joined(separator: " · "),
                    balanceAfter: balance, kind: kind,
                    transferToCardLast4: cardLast4, isCashWithdrawal: cash))
            }
            guard !txns.isEmpty else { throw ImportError.noTransactions }
            return ParsedStatement(provider: .discount, transactions: txns,
                                   latestBalance: latest.map { (account, $0.0, $0.1) })
        }
        return nil
    }
}

// MARK: - Bank line rules (shared by the Discount parser and bank CSVs)

public enum BankLineClassifier {
    public struct Result: Sendable, Equatable {
        public let kind: TxnKind
        public let cardLast4: String?
        public let isCashWithdrawal: Bool
    }

    /// Card bill payments → transfer to that card; ATM withdrawals → transfer to Cash; otherwise by sign.
    public static func classify(description desc: String, amount: Decimal) -> Result {
        var kind: TxnKind = amount < 0 ? .expense : .income
        var cardLast4: String?
        var cash = false
        if desc.contains("לכרטיס") || desc.contains("כרטיס אשראי") || desc.contains("ישראכרט") || desc.contains("מקס איט") || desc.contains("כאל") {
            if let d = ParseHelpers.firstMatch(#"(\d{4})\s*$"#, in: desc) ?? ParseHelpers.firstMatch(#"(\d{4})"#, in: desc) {
                cardLast4 = d
            }
            if desc.contains("חיוב") || cardLast4 != nil { kind = .transfer }
        }
        if desc.contains("משיכת מזומן") || desc.contains("כספומט") || desc.contains("משיכה מבנקט") {
            kind = .transfer
            cash = true
        }
        return Result(kind: kind, cardLast4: cardLast4, isCashWithdrawal: cash)
    }

    /// Re-reads a generic CSV's rows as a bank statement: CSV rows are stored card-style (positive = purchase),
    /// bank files use natural signs (negative = money out), and card payments / ATM lines become transfers.
    public static func reinterpretAsBank(_ txns: [ParsedTransaction], account: AccountRef, flipSigns: Bool) -> [ParsedTransaction] {
        txns.map { t in
            var b = t
            b.account = account
            if flipSigns { b.amount = -t.amount }
            let r = classify(description: t.rawDescription, amount: b.amount)
            b.kind = r.kind
            b.transferToCardLast4 = r.cardLast4
            b.isCashWithdrawal = r.isCashWithdrawal
            return b
        }
    }
}

// MARK: - Cal (פירוט עסקאות וזיכויים)

public enum CalParser {
    public static func parse(_ sheets: [Sheet]) throws -> ParsedStatement? {
        for sheet in sheets {
            guard let h = ParseHelpers.findHeaderRow(sheet.rows, containing: ["תאריך עסקה", "שם בית עסק", "סכום"]) else { continue }
            let header = sheet.rows[h]
            guard let cDate = ParseHelpers.columnIndex(header, ["תאריך עסקה"]),
                  let cMerchant = ParseHelpers.columnIndex(header, ["שם בית עסק", "שם בית העסק"]),
                  let cAmount = ParseHelpers.columnIndex(header, ["סכום בש\"ח", "סכום חיוב", "סכום"]) else { continue }
            let cCharge = ParseHelpers.columnIndex(header, ["מועד חיוב", "תאריך חיוב"])
            let cType = ParseHelpers.columnIndex(header, ["סוג עסקה"])
            let cNotes = ParseHelpers.columnIndex(header, ["הערות"])
            let cOrig = ParseHelpers.columnIndex(header, ["סכום עסקה"])

            let title = (0..<h).map { sheet.rows[$0].compactMap { $0 }.joined(separator: " ") }.joined(separator: " ")
            let last4 = ParseHelpers.firstMatch(#"כרטיס\s+\S+\s+(\d{4})"#, in: title)
                ?? ParseHelpers.firstMatch(#"(\d{4})\s*$"#, in: ParseHelpers.clean(title))

            var txns: [ParsedTransaction] = []
            var sum = Decimal(0)
            var reported: Decimal?
            var immediateCount = 0
            for r in (h + 1)..<max(h + 1, sheet.rows.count) {
                let rowText = sheet.rows[r].compactMap { $0 }.map { ParseHelpers.clean($0) }
                if let idx = rowText.firstIndex(where: { $0.contains("סה\"כ") }) {
                    let raw = sheet.rows[r]
                    for c in 0..<raw.count where ParseHelpers.clean(raw[c]) == rowText[idx] {
                        reported = ParseHelpers.decimal(sheet.cell(r, c + 1))
                    }
                    continue
                }
                guard let date = ParseHelpers.date(sheet.cell(r, cDate)),
                      let charged = ParseHelpers.decimal(sheet.cell(r, cAmount)) else { continue }
                let notesRaw = cNotes.map { ParseHelpers.clean(sheet.cell(r, $0)) } ?? ""
                if notesRaw.contains("מיידי") { immediateCount += 1 }
                let type = cType.map { ParseHelpers.clean(sheet.cell(r, $0)) } ?? ""

                var origAmount: Decimal?
                var origCurrency: String?
                if let usd = ParseHelpers.firstMatch(#"סכום העסקה הוא\s*([\d.,]+)\s*([$€£])"#, in: notesRaw) {
                    origAmount = ParseHelpers.decimal(usd)
                    origCurrency = ParseHelpers.currencyCode(ParseHelpers.firstMatch(#"סכום העסקה הוא\s*[\d.,]+\s*([$€£])"#, in: notesRaw))
                } else if let o = cOrig.flatMap({ ParseHelpers.decimal(sheet.cell(r, $0)) }), o != charged {
                    origAmount = o
                }
                if let o = origAmount { origAmount = charged < 0 ? o : -o }

                var installment: String?
                if let a = ParseHelpers.firstMatch(#"תשלום\s*(\d+)\s*מתוך\s*(\d+)"#, in: notesRaw),
                   let b = ParseHelpers.firstMatch(#"תשלום\s*(\d+)\s*מתוך\s*(\d+)"#, in: notesRaw, group: 2) {
                    installment = "\(a)/\(b)"
                } else if type.contains("תשלומים") { installment = "installments" }

                sum += charged
                txns.append(ParsedTransaction(
                    account: AccountRef(kind: .creditCard, identifier: last4, suggestedName: last4.map { "Cal •\($0)" } ?? "Cal"),
                    date: date,
                    chargeDate: cCharge.flatMap { ParseHelpers.date(sheet.cell(r, $0)) },
                    amount: -charged,
                    originalAmount: origAmount, originalCurrency: origCurrency,
                    rawDescription: ParseHelpers.clean(sheet.cell(r, cMerchant)),
                    installment: installment,
                    notes: notesRaw.isEmpty ? nil : notesRaw,
                    kind: .expense))
            }
            guard !txns.isEmpty else { throw ImportError.noTransactions }
            // Cards that charge the bank immediately are debit cards.
            if immediateCount * 2 > txns.count {
                for i in txns.indices { txns[i].account.kind = .debitCard }
            }
            var checks: [TotalCheck] = []
            if let reported {
                // Cal's footer total excludes foreign-currency-charged rows; ours are all ILS.
                checks.append(TotalCheck(label: sheet.name, reported: reported, computed: sum))
            }
            return ParsedStatement(provider: .cal, transactions: txns, totalChecks: checks)
        }
        return nil
    }
}

// MARK: - Generic CSV

public enum GenericCSVParser {
    public static func parse(_ text: String) throws -> ParsedStatement {
        let rows = CSV.parse(text)
        guard let h = rows.prefix(15).firstIndex(where: { row in
            let cells = row.map { ParseHelpers.clean($0).lowercased() }
            let hasDate = cells.contains { $0.contains("date") || $0.contains("תאריך") }
            let hasAmount = cells.contains { $0.contains("amount") || $0.contains("סכום") || $0.contains("חובה") }
            return hasDate && hasAmount
        }) else {
            throw ImportError.unsupportedFormat("This CSV needs a header row with Date and Amount columns.")
        }
        let header: [String?] = rows[h].map { ParseHelpers.clean($0).lowercased() }
        // Bank-style exports may have separate debit / credit columns instead of one signed amount.
        let cDebit = ParseHelpers.columnIndex(header, ["debit", "withdrawal", "חובה"])
        let cCredit = ParseHelpers.columnIndex(header, ["credit", "deposit", "זכות"])
        let splitColumns = cDebit != nil && cCredit != nil && cDebit != cCredit
        guard let cDate = ParseHelpers.columnIndex(header, ["date", "תאריך עסקה", "תאריך"]),
              let cAmount = splitColumns ? cDebit : ParseHelpers.columnIndex(header, ["amount", "סכום חיוב", "סכום בש\"ח", "סכום"]) else {
            throw ImportError.unsupportedFormat("Couldn't find Date and Amount columns.")
        }
        let cDesc = ParseHelpers.columnIndex(header, ["payee", "description", "merchant", "name", "שם בית העסק", "שם בית עסק", "תיאור"])
        let cCategory = ParseHelpers.columnIndex(header, ["category", "קטגוריה"])
        let cNotes = ParseHelpers.columnIndex(header, ["notes", "memo", "הערות"])

        var txns: [ParsedTransaction] = []
        for r in (h + 1)..<max(h + 1, rows.count) {
            let row = rows[r]
            func cell(_ c: Int?) -> String? { c.flatMap { $0 < row.count ? row[$0] : nil } }
            guard let date = ParseHelpers.date(cell(cDate)) else { continue }
            let value: Decimal
            if splitColumns {
                let debit = ParseHelpers.decimal(cell(cDebit)) ?? 0
                let credit = ParseHelpers.decimal(cell(cCredit)) ?? 0
                guard debit != 0 || credit != 0 else { continue }
                value = abs(debit) - abs(credit) // positive = money out → stored as a negative amount (natural sign)
            } else {
                guard let v = ParseHelpers.decimal(cell(cAmount)) else { continue }
                value = v
            }
            let category = ParseHelpers.clean(cell(cCategory))
            // Card-style CSV: positive = a purchase. Refund rows are negative.
            txns.append(ParsedTransaction(
                account: AccountRef(kind: .creditCard, identifier: nil, suggestedName: "Imported CSV"),
                date: date, amount: -value,
                rawDescription: ParseHelpers.clean(cell(cDesc)),
                issuerCategory: nil,
                notes: [category, ParseHelpers.clean(cell(cNotes))].filter { !$0.isEmpty && $0 != "רגילה" }.joined(separator: " · ").nilIfEmpty,
                kind: .expense))
        }
        guard !txns.isEmpty else { throw ImportError.noTransactions }
        var statement = ParsedStatement(provider: .genericCSV, transactions: txns, needsAccountSelection: true)
        statement.flipSignsForBank = !splitColumns
        return statement
    }
}

enum CSV {
    static func parse(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let delimiter: Character = {
            let firstLine = text.prefix(while: { $0 != "\n" })
            let commas = firstLine.filter { $0 == "," }.count
            let semis = firstLine.filter { $0 == ";" }.count
            let tabs = firstLine.filter { $0 == "\t" }.count
            if tabs > commas && tabs > semis { return "\t" }
            return semis > commas ? ";" : ","
        }()
        var it = text.makeIterator()
        var pending: Character? = nil
        while let ch = pending ?? it.next() {
            pending = nil
            if inQuotes {
                if ch == "\"" {
                    if let next = it.next() {
                        if next == "\"" { field.append("\"") } else { inQuotes = false; pending = next }
                    } else { inQuotes = false }
                } else { field.append(ch) }
            } else if ch == "\"" {
                inQuotes = true
            } else if ch == delimiter {
                row.append(field); field = ""
            } else if ch == "\n" || ch == "\r\n" || ch == "\r" {
                row.append(field); field = ""
                if !(row.count == 1 && row[0].isEmpty) { rows.append(row) }
                row = []
            } else {
                field.append(ch)
            }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        if let first = rows.first, let c = first.first, c.hasPrefix("\u{FEFF}") {
            rows[0][0] = String(c.dropFirst())
        }
        return rows
    }
}

enum HTMLTableReader {
    static func rows(_ html: String) -> [[String?]] {
        var result: [[String?]] = []
        let trs = html.components(separatedBy: "<tr").dropFirst()
        for tr in trs {
            let body = tr.components(separatedBy: "</tr>").first ?? tr
            var cells: [String?] = []
            let parts = body.components(separatedBy: "<t").dropFirst()
            for part in parts where part.hasPrefix("d") || part.hasPrefix("h") {
                guard let start = part.firstIndex(of: ">") else { continue }
                var inner = String(part[part.index(after: start)...])
                if let end = inner.range(of: "</t") { inner = String(inner[..<end.lowerBound]) }
                inner = inner.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                    .replacingOccurrences(of: "&nbsp;", with: " ")
                    .replacingOccurrences(of: "&amp;", with: "&")
                    .replacingOccurrences(of: "&quot;", with: "\"")
                let t = ParseHelpers.clean(inner)
                cells.append(t.isEmpty ? nil : t)
            }
            result.append(cells)
        }
        return result
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
