import Foundation

public enum MerchantNormalizer {
    /// Human-friendly merchant name:
    /// "APPLE.COM/BILL         ITUNES.COM    IE" → "APPLE.COM/BILL"
    /// "STEAMGAMES.COM 1234567 000-0000000   US" → "STEAMGAMES.COM"
    /// "חנות בע\"מ-צפון" → "חנות-צפון", "מש - קר בעמ" → "מש - קר"
    public static func displayName(_ raw: String) -> String {
        var s = ParseHelpers.clean(raw.replacingOccurrences(of: "\u{00A0}", with: " "))
        guard !s.isEmpty else { return raw }

        // Foreign card descriptors are fixed-width columns: name, city/site, country. Keep the first column.
        let rawCollapsedMarks = raw.replacingOccurrences(of: "\u{00A0}", with: " ")
        if rawCollapsedMarks.range(of: "   ") != nil {
            let first = rawCollapsedMarks.components(separatedBy: "   ")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
            if let first { s = ParseHelpers.clean(first) }
        }

        // Drop long digit runs (store numbers, phone numbers, reference codes).
        s = s.split(separator: " ").filter { token in
            let digits = token.filter(\.isNumber).count
            return !(digits >= 5 && Double(digits) / Double(token.count) > 0.6)
        }.joined(separator: " ")

        // Company suffixes.
        for suffix in ["בע\"מ", "בע''מ", "בעמ", "בע'מ", "בע״מ", "LTD", "Ltd", "ltd"] {
            s = s.replacingOccurrences(of: " " + suffix, with: "")
            s = s.replacingOccurrences(of: suffix + "-", with: "-")
            if s.hasSuffix(suffix), s.count > suffix.count + 1 { s = String(s.dropLast(suffix.count)) }
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " -,.").union(.whitespaces))
        return s.isEmpty ? ParseHelpers.clean(raw) : s
    }

    /// Matching key: lowercase, no quotes/geresh/punctuation, single spaces.
    public static func key(_ raw: String) -> String {
        let display = displayName(raw).lowercased()
        var out = ""
        var lastWasSpace = false
        for ch in display {
            if ch.isLetter || ch.isNumber {
                out.append(ch)
                lastWasSpace = false
            } else if ch == "\"" || ch == "'" || ch == "״" || ch == "׳" || ch == "`" {
                continue
            } else if !lastWasSpace {
                out.append(" ")
                lastWasSpace = true
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
}
