import Foundation
import RemCore

/// Everything a model request needs besides the text (all user-adjustable in the main panel).
struct RequestSpec {
    let model: String
    let system: String
    let temperature: Double
    let maxTokens: Int
    let thinking: Bool

    static func current(_ m: Module) -> RequestSpec {
        RequestSpec(model: Settings.model, system: Settings.prompt(m), temperature: Settings.temperature(m),
                    maxTokens: Settings.maxTokens(m), thinking: Settings.thinking)
    }

    /// The JSON body sent to DeepSeek (also shown in the main panel's preview).
    func body(text: String) -> [String: Any] {
        var b: [String: Any] = [
            "model": model,
            "messages": [["role": "system", "content": system], ["role": "user", "content": text]],
            "stream": true,
            "stream_options": ["include_usage": true],
            "thinking": ["type": thinking ? "enabled" : "disabled"],
            "max_tokens": maxTokens,
        ]
        if !thinking { b["temperature"] = temperature }    // ignored in thinking mode
        return b
    }
}

/// What Rem does with a selection, step by step (used by the hotkey flow and the rules tester).
struct Analysis {
    let cleaned: String          // shown as the original text
    let forModel: String         // what the model receives
    let kind: SelectionKind
    let dictionaryHit: Bool
}

/// Shared state: dictionary, examples, cleaner and the DeepSeek client.
final class Engine {
    static let shared = Engine()

    private(set) var dict: EcDict?
    private(set) var examples: ExampleStore?
    private(set) lazy var cleaner = TextCleaner(lexicon: dict.map { $0 as Lexicon } ?? NoLexicon())
    let client = DeepSeekClient()

    func load() {
        guard dict == nil else { return }
        dict = try? EcDict(path: Resources.dictPath)
        examples = try? ExampleStore(path: Resources.examplesPath)
    }

    func analyze(_ raw: String) -> Analysis {
        var display = cleaner.clean(raw)
        if display.count > 8000 { display = String(display.prefix(8000)) + " …" }
        let forModel = Settings.stripCitations ? TextCleaner.stripCitations(display) : display
        let kind = SelectionKind.classify(display, maxPhraseWords: Settings.phraseMaxWords)
        var hit = false
        switch kind {
        case .word(let w), .phrase(let w): hit = !(dict?.lookup(w).isEmpty ?? true)
        case .text: break
        }
        return Analysis(cleaned: display, forModel: forModel, kind: kind, dictionaryHit: hit)
    }
}

enum Resources {
    static func path(_ name: String, ext: String = "hcd") -> String {
        if let p = Bundle.main.path(forResource: name, ofType: ext) { return p }
        if let dir = ProcessInfo.processInfo.environment["REM_DATA"] { return "\(dir)/\(name).\(ext)" }
        // `swift run` from the repository root
        return FileManager.default.currentDirectoryPath + "/build/dict/\(name).\(ext)"
    }
    static var dictPath: String { path("ecdict") }
    static var examplesPath: String { path("examples") }
}

/// Used only if the dictionary file is missing: cleaning still works, without word re-joining.
struct NoLexicon: Lexicon {
    func isWord(_ w: String) -> Bool { false }
    func isCommonWord(_ w: String) -> Bool { false }
}

/// This process's memory as Activity Monitor shows it (physical footprint), in MB.
func memoryFootprintMB() -> Double {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let kr = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
    }
    return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
}
