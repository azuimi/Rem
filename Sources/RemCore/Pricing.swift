import Foundation

public struct TokenUsage: Equatable {
    public var promptTokens = 0
    public var completionTokens = 0
    public var cacheHitTokens = 0
    public var cacheMissTokens = 0

    public init(promptTokens: Int = 0, completionTokens: Int = 0, cacheHitTokens: Int = 0, cacheMissTokens: Int = 0) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.cacheHitTokens = cacheHitTokens
        self.cacheMissTokens = cacheMissTokens
    }

    /// From the `usage` object of a DeepSeek response.
    public init?(json: [String: Any]?) {
        guard let j = json else { return nil }
        promptTokens = j["prompt_tokens"] as? Int ?? 0
        completionTokens = j["completion_tokens"] as? Int ?? 0
        cacheHitTokens = j["prompt_cache_hit_tokens"] as? Int ?? 0
        cacheMissTokens = j["prompt_cache_miss_tokens"] as? Int ?? max(0, promptTokens - cacheHitTokens)
    }
}

/// DeepSeek `deepseek-flash` prices in CNY per 1M tokens (api-docs.deepseek.com/zh-cn, checked 2026-12-02).
/// Off-peak = half price. Peak: Mon–Fri 09:00–12:00 and 14:00–18:00 Beijing time
/// (Chinese public holidays are off-peak too; not modelled, so holiday costs are over-estimated).
public enum Pricing {
    public typealias Rates = (cacheHit: Double, cacheMiss: Double, output: Double)
    /// Peak rates, CNY per 1M tokens.
    public static let peak: Rates = (cacheHit: 0.04, cacheMiss: 2.0, output: 8.0)          // deepseek-flash
    public static let peakPro: Rates = (cacheHit: 0.30, cacheMiss: 9.0, output: 27.0)      // deepseek-v4-pro

    public static func rates(model: String) -> Rates { model.contains("pro") ? peakPro : peak }

    public static func isPeak(_ date: Date) -> Bool {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let c = cal.dateComponents([.weekday, .hour], from: date)
        guard let wd = c.weekday, let h = c.hour, (2...6).contains(wd) else { return false }   // 1 = Sunday
        return (9..<12).contains(h) || (14..<18).contains(h)
    }

    /// Cost in CNY.
    public static func cost(_ u: TokenUsage, at date: Date, model: String = "deepseek-flash") -> Double {
        let r = rates(model: model)
        let f = isPeak(date) ? 1.0 : 0.5
        let yuan = Double(u.cacheHitTokens) * r.cacheHit + Double(u.cacheMissTokens) * r.cacheMiss
            + Double(u.completionTokens) * r.output
        return yuan * f / 1_000_000
    }

    /// "yyyy-MM-dd" in Beijing time, for daily totals.
    public static func beijingDay(_ date: Date) -> String {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        let c = cal.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }
}
