import Foundation

public struct DefaultCategory: Sendable, Hashable {
    public let name: String
    public let symbol: String
    public let colorHex: String
    public let isIncome: Bool
}

public enum DefaultCategories {
    public static let uncategorized = "Uncategorized"

    public static let all: [DefaultCategory] = [
        .init(name: "Groceries", symbol: "cart", colorHex: "#2E9E5B", isIncome: false),
        .init(name: "Restaurants & Cafés", symbol: "fork.knife", colorHex: "#E07A2E", isIncome: false),
        .init(name: "Transport", symbol: "bus", colorHex: "#2F7FD8", isIncome: false),
        .init(name: "Fuel & Car", symbol: "fuelpump", colorHex: "#5B6B7A", isIncome: false),
        .init(name: "Bills & Utilities", symbol: "bolt", colorHex: "#C9A227", isIncome: false),
        .init(name: "Phone & Internet", symbol: "antenna.radiowaves.left.and.right", colorHex: "#6C5CE7", isIncome: false),
        .init(name: "Health & Pharmacy", symbol: "cross.case", colorHex: "#D64545", isIncome: false),
        .init(name: "Shopping", symbol: "bag", colorHex: "#C2185B", isIncome: false),
        .init(name: "Online Shopping", symbol: "shippingbox", colorHex: "#F06292", isIncome: false),
        .init(name: "Subscriptions & Digital", symbol: "play.rectangle", colorHex: "#8E44AD", isIncome: false),
        .init(name: "Entertainment", symbol: "gamecontroller", colorHex: "#9B59B6", isIncome: false),
        .init(name: "Education & Books", symbol: "book", colorHex: "#1E88A8", isIncome: false),
        .init(name: "Government & Fees", symbol: "building.2", colorHex: "#607D8B", isIncome: false),
        .init(name: "Bank Fees", symbol: "percent", colorHex: "#795548", isIncome: false),
        .init(name: "Insurance", symbol: "shield", colorHex: "#455A64", isIncome: false),
        .init(name: "Home", symbol: "house", colorHex: "#8D6E63", isIncome: false),
        .init(name: "Family", symbol: "figure.2.and.child.holdinghands", colorHex: "#F39C12", isIncome: false),
        .init(name: "Gifts & Donations", symbol: "gift", colorHex: "#E91E63", isIncome: false),
        .init(name: "Travel", symbol: "airplane", colorHex: "#00ACC1", isIncome: false),
        .init(name: "Personal Care", symbol: "comb", colorHex: "#FF8A65", isIncome: false),
        .init(name: "Other", symbol: "ellipsis.circle", colorHex: "#9E9E9E", isIncome: false),
        .init(name: "Untracked cash", symbol: "banknote.fill", colorHex: "#A1887F", isIncome: false),
        .init(name: uncategorized, symbol: "questionmark.circle", colorHex: "#B0B0B0", isIncome: false),
        .init(name: "Salary & Income", symbol: "arrow.down.circle", colorHex: "#2E7D32", isIncome: true),
        .init(name: "Refunds", symbol: "arrow.uturn.backward.circle", colorHex: "#43A047", isIncome: true),
        .init(name: "Transfers", symbol: "arrow.left.arrow.right", colorHex: "#78909C", isIncome: false),
        .init(name: "Savings", symbol: "banknote", colorHex: "#00897B", isIncome: false),
    ]

    public static var expenseNames: [String] {
        all.filter { !$0.isIncome && !["Transfers", "Savings", "Untracked cash", uncategorized].contains($0.name) }.map(\.name)
    }
}

public struct MerchantRuleSpec: Sendable, Hashable, Codable {
    public let pattern: String
    public let category: String
    public let kind: TxnKind?
    public init(pattern: String, category: String, kind: TxnKind? = nil) {
        self.pattern = pattern
        self.category = category
        self.kind = kind
    }
}

public struct Categorization: Sendable, Hashable {
    public enum Source: String, Sendable { case rule, dictionary, issuer, fallback }
    public let category: String
    public let kind: TxnKind?
    public let source: Source
}

public enum Categorizer {
    /// Order: your rules → built-in dictionary → issuer's category column → fallback.
    public static func categorize(description: String, issuerCategory: String?, amount: Decimal,
                                  kind: TxnKind, rules: [MerchantRuleSpec]) -> Categorization {
        if kind == .transfer { return Categorization(category: "Transfers", kind: nil, source: .fallback) }
        if kind == .savings { return Categorization(category: "Savings", kind: nil, source: .fallback) }

        let key = MerchantNormalizer.key(description)
        let rawKey = description.lowercased()

        // 1. User/AI rules: longest matching pattern wins (most specific).
        let ruleHit = rules
            .filter { r in
                let p = MerchantNormalizer.key(r.pattern)
                return !p.isEmpty && (key == p || key.contains(p))
            }
            .max { MerchantNormalizer.key($0.pattern).count < MerchantNormalizer.key($1.pattern).count }
        if let r = ruleHit { return Categorization(category: r.category, kind: r.kind, source: .rule) }

        // 2. Dictionary.
        if let hit = MerchantDictionary.lookup(key: key, raw: rawKey, isIncome: amount > 0 && kind == .income) {
            return Categorization(category: hit.category, kind: hit.kind, source: .dictionary)
        }

        // 3. Income on the bank account.
        if kind == .income { return Categorization(category: "Salary & Income", kind: nil, source: .fallback) }

        // 4. Issuer category.
        if let ic = issuerCategory, let mapped = IssuerCategoryMap.map(ic) {
            return Categorization(category: mapped, kind: nil, source: .issuer)
        }
        return Categorization(category: DefaultCategories.uncategorized, kind: nil, source: .fallback)
    }
}

public enum IssuerCategoryMap {
    static let table: [(String, String)] = [
        ("מזון", "Groceries"), ("סופרמרקט", "Groceries"), ("מכולת", "Groceries"),
        ("מסעדות", "Restaurants & Cafés"), ("קפה", "Restaurants & Cafés"), ("מזון מהיר", "Restaurants & Cafés"),
        ("תחבורה", "Transport"), ("רכב", "Fuel & Car"), ("דלק", "Fuel & Car"),
        ("חשמל וגז", "Bills & Utilities"), ("מים", "Bills & Utilities"),
        ("תקשורת", "Phone & Internet"), ("סלולר", "Phone & Internet"),
        ("רפואה", "Health & Pharmacy"), ("בתי מרקחת", "Health & Pharmacy"), ("בריאות", "Health & Pharmacy"), ("אופטיקה", "Health & Pharmacy"),
        ("אופנה", "Shopping"), ("ביגוד", "Shopping"), ("הנעלה", "Shopping"), ("חשמל ומחשבים", "Shopping"), ("צעצועים", "Shopping"),
        ("קוסמטיקה", "Personal Care"), ("טיפוח", "Personal Care"),
        ("פנאי", "Entertainment"), ("בידור", "Entertainment"), ("ספורט", "Entertainment"),
        ("ספרים", "Education & Books"), ("דפוס", "Education & Books"), ("חינוך", "Education & Books"), ("לימודים", "Education & Books"),
        ("עירייה", "Government & Fees"), ("ממשלה", "Government & Fees"),
        ("ביטוח", "Insurance"),
        ("עיצוב הבית", "Home"), ("ריהוט", "Home"), ("בית וגן", "Home"),
        ("טיסות", "Travel"), ("תיירות", "Travel"), ("מלון", "Travel"),
        ("העברת כספים", "Bank Fees"), ("שירותים פיננסיים", "Bank Fees"),
        ("שונות", "Other"),
    ]

    public static func map(_ issuer: String) -> String? {
        let s = ParseHelpers.clean(issuer)
        return table.first { s.contains($0.0) }?.1
    }
}

public enum MerchantDictionary {
    public struct Hit: Sendable { public let category: String; public let kind: TxnKind? }

    /// keyword (matched against the normalized key and the raw lowercase text) → category
    static let entries: [(keywords: [String], category: String, kind: TxnKind?)] = [
        (["דמי כרטיס", "עמלת", "עמלה", "דמי ניהול"], "Bank Fees", nil),
        (["שופרסל", "רמי לוי", "יוחננוף", "ויקטורי", "מגה בעיר", "טיב טעם", "אושר עד", "חצי חינם", "יינות ביתן", "קרפור", "מכולת", "am pm", "ampm", "supermarket", "super market", "awfar", "אופר", "מינימרקט", "פירות וירקות", "מעדני", "נתיב החסד", "קשת טעמים"], "Groceries", nil),
        (["ארומה", "aroma", "קפה", "cafe", "coffee", "מסעד", "שניצל", "פיצה", "pizza", "בורגר", "burger", "מקדונלד", "mcdonald", "ניו דלי", "שווארמה", "פלאפל", "וולט", "wolt", "תן ביס", "10bis", "סושי", "הסעדה", "קפיטריה", "מש - קר", "מש קר", "נאייקס", "nayax", "מכונות אוטומטיות", "גלידה", "מאפה", "starbucks", "kfc", "domino", "גרג", "לנדוור", "קפה קפה", "humus", "חומוס"], "Restaurants & Cafés", nil),
        (["רב קו", "רב-קו", "רבקו", "rav kav", "rav-kav", "דן חברה לתחבורה", "אגד", "egged", "מטרופולין", "אפיקים", "רכבת ישראל", "israel railways", "מ.תחבורה", "מ תחבורה", "רב- פס", "רב פס", "gett", "גט טקסי", "yango", "יאנגו", "uber", "מונית", "סופרבוס", "קווים", "נתיב אקספרס", "moovit", "bird", "lime"], "Transport", nil),
        (["פז", "דלק", "סונול", "דור אלון", "yellow", "ילו", "חניון", "חניה", "פנגו", "pango", "cellopark", "סלופארק", "כביש 6", "מוסך", "טסט", "צמיגים", "carwash"], "Fuel & Car", nil),
        (["חברת החשמל", "חשמל לישראל", "תאגיד מים", "ארנונה", "סופרגז", "פזגז", "אמישראגז", "ועד בית"], "Bills & Utilities", nil),
        (["go mobile", "גו מובייל", "פרטנר", "partner", "סלקום", "cellcom", "הוט", "hot mobile", "בזק", "bezeq", "גולן טלקום", "golan", "רמי לוי תקשורת", "we4g", "xfone", "jawwal", "ג'וואל", "wataniya", "ooredoo"], "Phone & Internet", nil),
        (["pharmacy", "פארם", "בית מרקחת", "מרקחת", "סופר פארם", "super-pharm", "אופטי", "optic", "כללית", "מכבי", "מאוחדת", "לאומית", "רופא", "מרפאה", "clinic", "dental", "שיניים", "hospital", "בית חולים", "מעבדה"], "Health & Pharmacy", nil),
        (["aliexpress", "amazon", "אמזון", "ebay", "temu", "shein", "iherb", "asos", "next.co", "magicmousetap", "etsy", "wish.com"], "Online Shopping", nil),
        (["apple.com", "itunes", "google", "playstation", "sony psn", "steam", "roblox", "netflix", "spotify", "disney", "youtube", "microsoft", "xbox", "nintendo", "openai", "chatgpt", "anthropic", "claude.ai", "adobe", "dropbox", "icloud", "patreon", "dreamstime", "canva", "zoom.us", "notion", "github"], "Subscriptions & Digital", nil),
        (["זארה", "zara", "h&m", "קסטרו", "castro", "פוקס", "גולף", "renuar", "terminal x", "טרמינל", "מגה ספורט", "נעלי", "shoes", "איקאה", "ikea", "הום סנטר", "ksp", "איביי", "מחסני חשמל", "שקם אלקטריק", "המשביר", "max stock", "מקס סטוק", "דולר סטור"], "Shopping", nil),
        (["סינמה", "cinema", "יס פלאנט", "yes planet", "סינמה סיטי", "הופעה", "כרטיסים", "eventim", "leaan", "באולינג", "לונה פארק", "מוזיאון", "איי סטודנט", "istudent"], "Entertainment", nil),
        (["library", "ספרי", "צומת ספרים", "סטימצקי", "steimatzky", "אוניברסיט", "university", "מכללה", "college", "קורס", "course", "udemy", "coursera", "שכר לימוד"], "Education & Books", nil),
        (["ביטוח לאומי", "המוסד לביטוח לאומי", "רשות המסים", "מס הכנסה", "עירית", "עיריית", "משרד הפנים", "רשות האוכלוסין", "דואר ישראל", "israel post", "משרד התחבורה", "אגרה", "קנס"], "Government & Fees", nil),
        (["ביטוח", "הראל", "מגדל", "הפניקס", "כלל ביטוח", "מנורה", "איילון", "insurance", "ליברה"], "Insurance", nil),
        (["טיסה", "אל על", "el al", "elal", "wizz", "ryanair", "easyjet", "booking.com", "airbnb", "expedia", "hotel", "מלון", "אגודה", "agoda", "אילת"], "Travel", nil),
        (["מספרה", "barber", "salon", "קוסמטיק", "מניקור", "ספא", "spa"], "Personal Care", nil),
        (["תרומה", "donation", "עמותת"], "Gifts & Donations", nil),
    ]

    static let incomeEntries: [(keywords: [String], category: String)] = [
        (["משכורת", "שכר", "salary", "האונ' העבר", "האוני העבר", "ביטוח לאומי", "קצבה", "מילגה", "מלגה"], "Salary & Income"),
        (["החזר", "זיכוי", "refund"], "Refunds"),
    ]

    public static func lookup(key: String, raw: String, isIncome: Bool) -> Hit? {
        if isIncome {
            for e in incomeEntries where e.keywords.contains(where: { matches($0, key: key, raw: raw) }) {
                return Hit(category: e.category, kind: nil)
            }
            return nil
        }
        for e in entries where e.keywords.contains(where: { matches($0, key: key, raw: raw) }) {
            return Hit(category: e.category, kind: e.kind)
        }
        return nil
    }

    private static func matches(_ keyword: String, key: String, raw: String) -> Bool {
        let k = keyword.lowercased()
        let nk = MerchantNormalizer.key(k)
        guard nk.count >= 2 else { return false }
        // Short keywords (e.g. "פז", "דלק", "hot") must match a whole word to avoid false positives.
        if nk.count <= 3 { return key.split(separator: " ").contains { $0 == nk } }
        return raw.contains(k) || key.contains(nk)
    }
}
