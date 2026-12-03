import Foundation

/// What the model is asked to do. Each module is one streamed request.
/// System prompts are fixed and come first so DeepSeek's prefix cache can reuse them (cheaper, faster).
public enum Module: String, CaseIterable {
    case translate, terms, examples

    /// Modules the user can choose to run automatically for every text selection.
    public static let autoRunnable: [Module] = [.terms]

    public var title: String {
        switch self {
        case .translate: return "DeepSeek 翻译"
        case .terms: return "术语解释"
        case .examples: return "AI 例句"
        }
    }

    public var chipTitle: String {
        switch self {
        case .translate: return "AI 翻译"
        case .terms: return "术语解释"
        case .examples: return "AI 例句"
        }
    }

    /// SF Symbol for the card header / chip.
    public var symbol: String {
        switch self {
        case .translate: return "sparkles"
        case .terms: return "graduationcap"
        case .examples: return "text.quote"
        }
    }

    public var maxTokens: Int { self == .translate ? 4096 : 1000 }
    /// DeepSeek recommends 1.3 for translation; explanations are steadier a bit lower.
    public var temperature: Double { self == .translate ? 1.3 : 1.0 }

    public var systemPrompt: String {
        switch self {
        case .translate:
            return """
            你是一名专业的英译中译者，擅长学术论文和技术文献。把用户发来的英文翻译成准确、通顺的简体中文。
            要求：
            1. 只输出译文，不要解释，不要加引号、标题或前言。
            2. 文本可能是从 PDF 复制的，可能残留断行、被拆开的单词或引用编号，请按作者本意翻译。
            3. 专业术语译法要准确；关键术语第一次出现时，在中文后用括号保留英文，例如：水印（watermarking）。
            4. 模型名、数据集名、人名、代码、公式和变量保持原样。
            5. 如果用户发来的是中文，就把它翻译成英文。
            """
        case .terms:
            return """
            你是相关领域的研究者。找出用户发来的英文中对理解最关键的专业术语和缩写（最多 6 个）。
            用简体中文逐条解释，格式：**术语（中文译名）** — 一两句话说明它是什么、在这段话里指什么。
            不要解释常见词。如果没有专业术语，只回复“无”。
            """
        case .examples:
            return """
            用户发来一个英文单词或短语。给出 3 个自然、地道的英文例句，展示它最常见的用法（优先学术和科技语境，其次日常）。
            格式（不要任何其他内容）：
            1. 英文例句，其中这个词用 **粗体** 标出
               中文翻译
            """
        }
    }
}

/// How to present a selection.
public enum SelectionKind: Equatable {
    case word(String)      // single English word → dictionary card
    case phrase(String)    // 2–4 English words → dictionary (if found) + translation
    case text              // anything else → translation

    /// Rules: trim surrounding spaces/punctuation/quotes; if what's left is ≤ 60 characters of English
    /// words (letters, "-", "'"): 1 word → .word, 2…maxPhraseWords words → .phrase; otherwise → .text.
    public static func classify(_ s: String, maxPhraseWords: Int = 4) -> SelectionKind {
        let trimmed = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: "\"'“”‘’()[]{}<>,.;:!?…")))
        guard !trimmed.isEmpty, trimmed.count <= 60 else { return .text }
        let isWordChar: (Character) -> Bool = { $0.isASCII && ($0.isLetter || $0 == "-" || $0 == "'") }
        let tokens = trimmed.split(separator: " ")
        guard tokens.allSatisfy({ $0.allSatisfy(isWordChar) && $0.first!.isLetter }) else { return .text }
        if tokens.count == 1 { return .word(String(tokens[0])) }
        if tokens.count <= maxPhraseWords { return .phrase(tokens.joined(separator: " ")) }
        return .text
    }
}

/// Inflections and exam tags from ECDICT codes.
public enum Inflection {
    public static func name(_ code: Character) -> String? {
        switch code {
        case "p": return "过去式"
        case "d": return "过去分词"
        case "i": return "现在分词"
        case "3": return "三单"
        case "r": return "比较级"
        case "t": return "最高级"
        case "s": return "复数"
        default: return nil
        }
    }

    /// Word forms of a lemma's exchange field, same form merged: [("过去式/过去分词", "networked"), …]
    public static func forms(exchange: String) -> [(label: String, form: String)] {
        var order: [String] = []
        var labels: [String: [String]] = [:]
        for code in ["s", "3", "p", "d", "i", "r", "t"] {
            for part in exchange.split(separator: "/") {
                let kv = part.split(separator: ":", maxSplits: 1)
                guard kv.count == 2, kv[0] == code, let n = name(Character(code)) else { continue }
                let form = String(kv[1])
                if labels[form] == nil { order.append(form) }
                labels[form, default: []].append(n)
            }
        }
        return order.map { (labels[$0]!.joined(separator: "/"), $0) }
    }

    public static func tagNames(_ tag: String) -> [String] {
        let map = ["zk": "中考", "gk": "高考", "cet4": "四级", "cet6": "六级", "ky": "考研",
                   "toefl": "托福", "ielts": "雅思", "gre": "GRE"]
        return tag.split(separator: " ").compactMap { map[String($0)] }
    }
}

public enum Phonetic {
    /// ECDICT writes IPA with ASCII stand-ins: 'netwә:k → ˈnetwəːk
    public static func normalize(_ p: String) -> String {
        var s = ""
        for ch in p {
            switch ch {
            case "'": s.append("ˈ")
            case ",": s.append("ˌ")
            case ":": s.append("ː")
            case "ә": s.append("ə")      // Cyrillic schwa → IPA schwa
            case "ɚ": s.append("ər")
            default: s.append(ch)
            }
        }
        return s
    }
}

/// ECDICT abbreviates parts of speech; show the familiar forms.
public enum PartOfSpeech {
    /// Splits "n. 网络, 广播网" into ("n.", "网络, 广播网"); "[计] 网络" into ("计", "网络") with isDomain.
    public static func split(_ line: String) -> (pos: String?, isDomain: Bool, text: String) {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("["), let close = t.firstIndex(of: "]") {
            let tag = String(t[t.index(after: t.startIndex)..<close])
            return (tag, true, t[t.index(after: close)...].trimmingCharacters(in: .whitespaces))
        }
        if let r = t.range(of: #"^(?:[a-z]+\.)(?:\s*(?:&|/)\s*[a-z]+\.)*"#, options: .regularExpression) {
            var pos = String(t[r])
            if pos == "a." { pos = "adj." }
            return (pos, false, t[r.upperBound...].trimmingCharacters(in: .whitespaces))
        }
        return (nil, false, t)
    }
}
