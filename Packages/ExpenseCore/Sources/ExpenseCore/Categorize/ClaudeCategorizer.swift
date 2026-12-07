import Foundation

/// Optional AI fallback: asks Claude to pick a category for merchants no rule/dictionary recognized.
/// Privacy: only merchant names are sent — no amounts, dates, or account details.
public struct ClaudeCategorizer: Sendable {
    public enum ClaudeError: Error, LocalizedError {
        case http(Int, String)
        case refused
        case truncated
        case badResponse

        public var errorDescription: String? {
            switch self {
            case .http(let code, let msg):
                if code == 401 { return "Claude API key was rejected (401). Check the key in Settings." }
                if code == 429 { return "Claude API rate limit reached. Try again in a minute." }
                return "Claude API error \(code): \(msg)"
            case .refused: return "Claude declined to categorize these merchants."
            case .truncated: return "Claude's answer was cut off."
            case .badResponse: return "Couldn't read Claude's answer."
            }
        }
    }

    public static let model = "claude-haiku-5-5"
    public static let endpoint = URL(string: "https://api.anthropic.com/v1/messages")!

    let apiKey: String
    let session: URLSession

    public init(apiKey: String, session: URLSession = .shared) {
        self.apiKey = apiKey
        self.session = session
    }

    /// Returns merchant → category (only categories from `categories`). Batches of up to 100 merchants.
    public func categorize(merchants: [String], categories: [String]) async throws -> [String: String] {
        let unique = Array(Set(merchants.filter { !$0.isEmpty })).sorted()
        guard !unique.isEmpty else { return [:] }
        var result: [String: String] = [:]
        for start in stride(from: 0, to: unique.count, by: 100) {
            let batch = Array(unique[start..<min(start + 100, unique.count)])
            let part = try await categorizeBatch(batch, categories: categories)
            result.merge(part) { a, _ in a }
        }
        return result
    }

    func makeRequestBody(_ merchants: [String], categories: [String]) throws -> Data {
        let schema: [String: Any] = [
            "type": "object",
            "properties": [
                "results": [
                    "type": "array",
                    "items": [
                        "type": "object",
                        "properties": [
                            "merchant": ["type": "string"],
                            "category": ["type": "string", "enum": categories],
                        ],
                        "required": ["merchant", "category"],
                        "additionalProperties": false,
                    ],
                ],
            ],
            "required": ["results"],
            "additionalProperties": false,
        ]
        let system = """
        You categorize card and bank transaction merchant names for a personal expense tracker used in Israel. \
        Names may be in Hebrew, Arabic or English, abbreviated, or include branch/location text. \
        For each merchant, choose the single best category from the allowed list. Use "Other" when unsure. \
        Return every merchant exactly as given.
        """
        let user = "Merchants:\n" + merchants.map { "- \($0)" }.joined(separator: "\n")
        let body: [String: Any] = [
            "model": Self.model,
            "max_tokens": 8000,
            "system": system,
            "output_config": [
                "effort": "low",
                "format": ["type": "json_schema", "schema": schema],
            ],
            "messages": [["role": "user", "content": user]],
        ]
        return try JSONSerialization.data(withJSONObject: body)
    }

    func categorizeBatch(_ merchants: [String], categories: [String]) async throws -> [String: String] {
        var req = URLRequest(url: Self.endpoint)
        req.httpMethod = "POST"
        req.timeoutInterval = 90
        req.setValue("application/json", forHTTPHeaderField: "content-type")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
        req.httpBody = try makeRequestBody(merchants, categories: categories)

        let (data, response) = try await session.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])
                .flatMap { ($0["error"] as? [String: Any])?["message"] as? String } ?? ""
            throw ClaudeError.http(status, msg)
        }
        return try Self.parseResponse(data, merchants: merchants, categories: categories)
    }

    static func parseResponse(_ data: Data, merchants: [String], categories: [String]) throws -> [String: String] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw ClaudeError.badResponse }
        switch obj["stop_reason"] as? String {
        case "refusal": throw ClaudeError.refused
        case "max_tokens": throw ClaudeError.truncated
        default: break
        }
        let blocks = obj["content"] as? [[String: Any]] ?? []
        guard let text = blocks.first(where: { $0["type"] as? String == "text" })?["text"] as? String,
              let json = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              let results = json["results"] as? [[String: Any]] else { throw ClaudeError.badResponse }
        let allowed = Set(categories)
        let requested = Set(merchants)
        var out: [String: String] = [:]
        for r in results {
            guard let m = r["merchant"] as? String, let c = r["category"] as? String,
                  allowed.contains(c), requested.contains(m) else { continue }
            out[m] = c
        }
        return out
    }
}
