import Foundation

enum ParseHelpers {
    /// Parses "1,234.50", "₪ 19.8", "1234.56₪", "-19.8", "(12.00)" into a Decimal.
    static func decimal(_ raw: String?) -> Decimal? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        var negative = false
        if s.hasPrefix("(") && s.hasSuffix(")") {
            negative = true
            s = String(s.dropFirst().dropLast())
        }
        // Unicode minus / RTL marks
        s = s.replacingOccurrences(of: "\u{2212}", with: "-")
        let allowed = Set("0123456789.-Ee")
        s = String(s.filter { allowed.contains($0) })
        if s.hasSuffix("-"), !s.hasPrefix("-") { // "19.8-" (some bank exports)
            s = "-" + s.dropLast()
        }
        guard !s.isEmpty, s != "-", s != "." else { return nil }
        guard let d = Decimal(string: s, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        // Round to agorot to remove binary floating noise like 19.800000000000001
        var value = negative ? -d : d
        var rounded = Decimal()
        NSDecimalRound(&rounded, &value, 2, .plain)
        return rounded
    }

    /// Accepts Excel serial numbers ("46027"), "dd-MM-yyyy", "dd/MM/yyyy", "dd.MM.yy", "yyyy-MM-dd".
    static func date(_ raw: String?) -> LocalDate? {
        guard let s0 = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s0.isEmpty else { return nil }
        let s = s0.filter { !$0.isWhitespace || $0 == " " }
        if let serial = Double(s), !s.contains("-"), !s.contains("/") {
            return LocalDate(excelSerial: serial)
        }
        let parts = s.split(whereSeparator: { "-/.".contains($0) || $0 == " " }).map(String.init)
        guard parts.count >= 3, let a = Int(parts[0]), let b = Int(parts[1]), let c = Int(parts[2]) else { return nil }
        if parts[0].count == 4 { // yyyy-MM-dd
            return valid(a, b, c)
        }
        let year = c < 100 ? 2000 + c : c
        return valid(year, b, a) // dd-MM-yyyy (Israeli order)
    }

    private static func valid(_ y: Int, _ m: Int, _ d: Int) -> LocalDate? {
        guard (1...12).contains(m), (1...31).contains(d), (1990...2100).contains(y) else { return nil }
        return LocalDate(year: y, month: m, day: d)
    }

    /// Collapses whitespace/newlines and strips RTL/LTR marks so header matching is reliable.
    static func clean(_ s: String?) -> String {
        guard let s else { return "" }
        let marks: Set<Character> = ["\u{200E}", "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}", "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}", "\u{FEFF}"]
        let noMarks = String(s.filter { !marks.contains($0) })
        return noMarks.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
    }

    /// Finds the first row whose cells contain every needle (substring match, cleaned).
    static func findHeaderRow(_ rows: [[String?]], containing needles: [String], searchLimit: Int = 30) -> Int? {
        for (i, row) in rows.prefix(searchLimit).enumerated() {
            let cells = row.map { clean($0) }
            if needles.allSatisfy({ n in cells.contains(where: { $0.contains(n) }) }) { return i }
        }
        return nil
    }

    static func columnIndex(_ header: [String?], _ candidates: [String]) -> Int? {
        let cells = header.map { clean($0) }
        for c in candidates {
            if let i = cells.firstIndex(where: { $0 == c }) { return i }
        }
        for c in candidates {
            if let i = cells.firstIndex(where: { $0.contains(c) }) { return i }
        }
        return nil
    }

    static func firstMatch(_ pattern: String, in text: String, group: Int = 1) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range), m.numberOfRanges > group,
              let r = Range(m.range(at: group), in: text) else { return nil }
        return String(text[r])
    }

    static func currencyCode(_ symbol: String?) -> String? {
        guard let s = symbol?.trimmingCharacters(in: .whitespaces), !s.isEmpty else { return nil }
        switch s {
        case "₪", "ש\"ח", "שח", "ILS", "NIS": return "ILS"
        case "$", "USD", "דולר": return "USD"
        case "€", "EUR", "אירו": return "EUR"
        case "£", "GBP": return "GBP"
        default: return s.uppercased()
        }
    }
}
