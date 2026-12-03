import Foundation
import RemCore
import Security

/// User preferences (UserDefaults). Keys are shared with the SwiftUI main panel (@AppStorage).
enum Settings {
    private static let d = UserDefaults.standard

    enum Key {
        static let model = "model", thinking = "thinking", phraseMaxWords = "phraseMaxWords"
        static let translateSingleWords = "translateSingleWords", stripCitations = "stripCitations"
        static let autoTerms = "autoTerms", debugLog = "debugLog"
        static let pdfOutput = "pdf.output", pdfGlossary = "pdf.glossary", pdfOutputDir = "pdf.outputDir"
        static func prompt(_ m: Module) -> String { "prompt.\(m.rawValue)" }
        static func temperature(_ m: Module) -> String { "temperature.\(m.rawValue)" }
        static func maxTokens(_ m: Module) -> String { "maxTokens.\(m.rawValue)" }
    }

    static let models: [(id: String, name: String, note: String)] = [
        ("deepseek-flash", "DeepSeek V4.1 Flash", "快、便宜，日常够用"),
        ("deepseek-v4-pro", "DeepSeek V4 Pro", "更强，价格约 4.5 倍"),
    ]

    static var model: String { d.string(forKey: Key.model) ?? "deepseek-flash" }
    /// Deep thinking: better on hard text, but ~10× the output tokens and slower first token.
    static var thinking: Bool { d.bool(forKey: Key.thinking) }

    /// Optional modules that run automatically for every text selection.
    static var autoModules: Set<Module> {
        get { d.bool(forKey: Key.autoTerms) ? [.terms] : [] }
        set { d.set(newValue.contains(.terms), forKey: Key.autoTerms) }
    }

    /// Remove "[12, 15]" citation numbers before sending text to the model (display keeps them).
    static var stripCitations: Bool {
        get { d.object(forKey: Key.stripCitations) as? Bool ?? true }
        set { d.set(newValue, forKey: Key.stripCitations) }
    }

    static var phraseMaxWords: Int { (d.object(forKey: Key.phraseMaxWords) as? Int) ?? 4 }
    /// Also ask the model about single words (default: dictionary only, free).
    static var translateSingleWords: Bool { d.bool(forKey: Key.translateSingleWords) }

    // prompts: nil / absent = built-in default
    static func prompt(_ m: Module) -> String { d.string(forKey: Key.prompt(m)) ?? m.systemPrompt }
    static func temperature(_ m: Module) -> Double { (d.object(forKey: Key.temperature(m)) as? Double) ?? m.temperature }
    static func maxTokens(_ m: Module) -> Int { (d.object(forKey: Key.maxTokens(m)) as? Int) ?? m.maxTokens }
    static func isCustomized(_ m: Module) -> Bool {
        [Key.prompt(m), Key.temperature(m), Key.maxTokens(m)].contains { d.object(forKey: $0) != nil }
    }
    static func resetPrompt(_ m: Module) {
        [Key.prompt(m), Key.temperature(m), Key.maxTokens(m)].forEach { d.removeObject(forKey: $0) }
    }

    /// Global hotkey (Carbon key code + modifiers) and how to display it.
    static var hotKey: (keyCode: UInt32, modifiers: UInt32, display: String) {
        get {
            guard let code = d.object(forKey: "hotKey.code") as? Int, let mods = d.object(forKey: "hotKey.mods") as? Int,
                  let disp = d.string(forKey: "hotKey.display") else { return (2, 256, "⌘D") }   // kVK_ANSI_D, cmdKey
            return (UInt32(code), UInt32(mods), disp)
        }
        set {
            d.set(Int(newValue.keyCode), forKey: "hotKey.code")
            d.set(Int(newValue.modifiers), forKey: "hotKey.mods")
            d.set(newValue.display, forKey: "hotKey.display")
        }
    }

    // PDF translation
    static var pdfOutput: String { d.string(forKey: Key.pdfOutput) ?? "both" }        // both | dual | mono
    static var pdfGlossary: Bool { d.object(forKey: Key.pdfGlossary) as? Bool ?? true }
    static var pdfOutputDir: String? { d.string(forKey: Key.pdfOutputDir).flatMap { $0.isEmpty ? nil : $0 } }

    /// Write timing lines to ~/Library/Logs/Rem.log
    static var debugLog: Bool { d.bool(forKey: Key.debugLog) }

    /// Last DeepSeek server address that worked on this network.
    static var lastGoodIP: String? {
        get { d.string(forKey: "lastGoodIP") }
        set { d.set(newValue, forKey: "lastGoodIP") }
    }
}

/// API spending: today (Beijing day) and all-time.
enum CostTracker {
    private static let d = UserDefaults.standard

    static func add(_ usage: TokenUsage, model: String = Settings.model, at date: Date = Date()) {
        add(yuan: Pricing.cost(usage, at: date, model: model), at: date)
    }

    static func add(yuan: Double, at date: Date = Date()) {
        let day = Pricing.beijingDay(date)
        if d.string(forKey: "cost.day") != day {
            d.set(day, forKey: "cost.day"); d.set(0.0, forKey: "cost.yuan"); d.set(0, forKey: "cost.calls")
        }
        d.set(d.double(forKey: "cost.yuan") + yuan, forKey: "cost.yuan")
        d.set(d.integer(forKey: "cost.calls") + 1, forKey: "cost.calls")
        d.set(d.double(forKey: "cost.total") + yuan, forKey: "cost.total")
    }

    static func today() -> (yuan: Double, calls: Int) {
        guard d.string(forKey: "cost.day") == Pricing.beijingDay(Date()) else { return (0, 0) }
        return (d.double(forKey: "cost.yuan"), d.integer(forKey: "cost.calls"))
    }

    static var total: Double { d.double(forKey: "cost.total") }
}

/// The DeepSeek API key lives in the login keychain, readable only by this app's signature.
enum APIKeyStore {
    private static let service = "dev.rem.Rem"
    private static let account = "deepseek-api-key"
    private static var cached: String?

    static func get() -> String? {
        if let c = cached { return c }
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data,
              let s = String(data: data, encoding: .utf8), !s.isEmpty else { return nil }
        cached = s
        return s
    }

    static func delete() -> Bool {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account]
        cached = nil
        return SecItemDelete(q as CFDictionary) == errSecSuccess
    }

    @discardableResult
    static func set(_ key: String) -> Bool {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return false }
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                   kSecAttrAccount as String: account]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = Data(k.utf8)
        add[kSecAttrLabel as String] = "Rem DeepSeek API Key"
        let ok = SecItemAdd(add as CFDictionary, nil) == errSecSuccess
        if ok { cached = k }
        return ok
    }
}

/// Optional debug log (enable: defaults write dev.rem.Rem debugLog -bool YES).
enum Log {
    private static let queue = DispatchQueue(label: "rem.log")
    private static var handle: FileHandle?

    static func debug(_ msg: @autoclosure () -> String) {
        guard Settings.debugLog else { return }
        let line = "\(ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime, .withFractionalSeconds])) \(msg())\n"
        queue.async {
            if handle == nil {
                let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Rem.log")
                if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
                handle = try? FileHandle(forWritingTo: url)
                _ = try? handle?.seekToEnd()
            }
            handle?.write(Data(line.utf8))
        }
    }
}

/// Milliseconds since `t`.
func ms(since t: DispatchTime) -> Double {
    Double(DispatchTime.now().uptimeNanoseconds - t.uptimeNanoseconds) / 1e6
}
