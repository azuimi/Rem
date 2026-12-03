import Foundation

/// What the cleaner needs to know about English words.
public protocol Lexicon {
    /// `w` is lowercase ASCII letters. True if it is a dictionary word or an inflected form.
    func isWord(_ w: String) -> Bool
    /// True if the word (or its lemma) is a "real" word: has a frequency rank, Collins/Oxford mark or exam tag.
    func isCommonWord(_ w: String) -> Bool
}

/// Repairs text copied out of PDFs (line breaks inside sentences, words split at line ends,
/// ligatures, invisible characters) and optionally removes numeric citations like "[3, 7–9]".
///
/// Word re-joining rule ("R3"), chosen by measuring 32,462 line breaks in 74 English papers
/// (tools/eval_dehyphen.py): 0.59% errors, most remaining ones harmless ("large scale").
public struct TextCleaner {
    public let lexicon: Lexicon

    public init(lexicon: Lexicon) { self.lexicon = lexicon }

    static let prefixes: Set<String> = ["pre", "multi", "sub", "super", "non", "un", "re", "dis", "inter", "over",
                                        "under", "semi", "anti", "micro", "macro", "meta", "hyper", "auto", "post",
                                        "mis", "out", "co", "de", "intra", "poly"]

    // MARK: - Public API

    /// Text for display: line breaks repaired, citations kept.
    public func clean(_ raw: String) -> String {
        let paragraphs = splitParagraphs(normalize(raw))
        return paragraphs.map(joinLines).filter { !$0.isEmpty }.joined(separator: "\n")
    }

    /// Removes numeric citations "[12]", "[1, 4–6, 8]" (with the space before them).
    public static func stripCitations(_ s: String) -> String {
        var out = s.replacingOccurrences(
            of: #"\s?\[\s*\d+(?:\s*[–—-]\s*\d+)?(?:\s*[,;]\s*\d+(?:\s*[–—-]\s*\d+)?)*\s*\]"#,
            with: "", options: .regularExpression)
        out = out.replacingOccurrences(of: #" +([,.;:)])"#, with: "$1", options: .regularExpression)
        return out
    }

    /// Edge-style break "expen⏎ditures" (hyphen already deleted): join without a space?
    public func shouldJoinDropped(_ a: String, _ b: String) -> Bool {
        guard a.count >= 2, b.count >= 3 else { return false }   // TeX never splits closer to a word edge
        let la = a.lowercased(), lb = b.lowercased(), j = la + lb
        if Self.prefixes.contains(la) && lexicon.isWord(j) { return true }
        if lexicon.isWord(la) && lexicon.isWord(lb) {
            return lexicon.isWord(j) && lexicon.isCommonWord(j)
        }
        return lexicon.isWord(j) || (!lexicon.isWord(la) && !lexicon.isWord(lb))
    }

    /// Break with the hyphen still present "expen-⏎ditures". True = drop the hyphen and join;
    /// false = keep the hyphen (compound like "state-of-the-⏎art", "DNN-⏎Watermarking").
    public func shouldDropHyphen(_ a: String, _ b: String, nextStartsLowercase: Bool) -> Bool {
        let la = a.lowercased(), lb = b.lowercased(), j = la + lb
        if nextStartsLowercase && lexicon.isWord(j) { return true }
        if !nextStartsLowercase { return false }                     // "DNN-⏎Watermarking"
        if lexicon.isWord(la) && lexicon.isWord(lb) { return false } // "state-of-the-⏎art"
        return true                                                   // unknown word split: "Neurocomput-⏎ing"
    }

    // MARK: - Steps

    /// Unify line breaks, spaces, hyphens; expand ligatures; drop invisible characters.
    func normalize(_ raw: String) -> String {
        let scalars = Array(raw.unicodeScalars)
        var out = String.UnicodeScalarView()
        out.reserveCapacity(scalars.count)
        var i = 0
        while i < scalars.count {
            let u = scalars[i]
            switch u.value {
            case 0x0D:                                   // \r\n or lone \r
                out.append("\n")
                if i + 1 < scalars.count, scalars[i + 1].value == 0x0A { i += 1 }
            case 0x2028, 0x2029, 0x0085, 0x0B, 0x0C:
                out.append("\n")
            case 0x09, 0x00A0, 0x2000...0x200A, 0x202F, 0x205F:
                out.append(" ")
            case 0x200B, 0x200C, 0x200D, 0x2060, 0xFEFF:
                break
            case 0x00AD:                                 // soft hyphen: meaningful only at a line end
                var k = i + 1
                while k < scalars.count, scalars[k].value == 0x20 { k += 1 }
                if k < scalars.count, scalars[k].value == 0x0A || scalars[k].value == 0x0D { out.append("-") }
            case 0x2010, 0x2011:
                out.append("-")
            case 0xFB00: out.append(contentsOf: "ff".unicodeScalars)
            case 0xFB01: out.append(contentsOf: "fi".unicodeScalars)
            case 0xFB02: out.append(contentsOf: "fl".unicodeScalars)
            case 0xFB03: out.append(contentsOf: "ffi".unicodeScalars)
            case 0xFB04: out.append(contentsOf: "ffl".unicodeScalars)
            case 0xFB05, 0xFB06: out.append(contentsOf: "st".unicodeScalars)
            default:
                if u.value < 0x20 && u.value != 0x0A { break }   // other control characters
                out.append(u)
            }
            i += 1
        }
        return String(out)
    }

    /// Paragraphs are separated by blank lines; returns trimmed, non-empty lines per paragraph.
    func splitParagraphs(_ s: String) -> [[Substring]] {
        var paras: [[Substring]] = [[]]
        for line in s.split(separator: "\n", omittingEmptySubsequences: false) {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.isEmpty {
                if !(paras.last!.isEmpty) { paras.append([]) }
            } else {
                paras[paras.count - 1].append(Substring(t))
            }
        }
        return paras.filter { !$0.isEmpty }
    }

    func joinLines(_ lines: [Substring]) -> String {
        guard var out = lines.first.map(String.init) else { return "" }
        for line in lines.dropFirst() { append(&out, line) }
        return collapseSpaces(out)
    }

    private func append(_ out: inout String, _ b: Substring) {
        guard let last = out.last, let first = b.first else { out += b; return }

        // 1) "expen-" + "ditures": hyphen still there (Preview, Acrobat, Chrome…)
        if last == "-", out.count >= 2 {
            let beforeHyphen = out[out.index(before: out.index(before: out.endIndex))]
            if beforeHyphen.isASCIILetter, first.isASCIILetter {
                let a = trailingLetters(String(out.dropLast()))
                let bw = leadingLetters(b)
                if shouldDropHyphen(a, bw, nextStartsLowercase: first.isLowercase) { out.removeLast() }
                out += b
                return
            }
        }
        // 2) CJK on both sides: no space
        if last.isCJK && first.isCJK { out += b; return }

        // 3) "expen" + "ditures": hyphen deleted by the viewer (Edge)
        if last.isASCIILetter, first.isASCIILetter, first.isLowercase {
            let a = trailingLetters(out), bw = leadingLetters(b)
            // a must be a whole token ("state-of-the" counts the "the" part; digits/underscores don't)
            let beforeA = out.dropLast(a.count).last
            let aIsToken = beforeA.map { !$0.isLetter && !$0.isNumber && $0 != "_" } ?? true
            if aIsToken, shouldJoinDropped(a, bw) { out += b; return }
        }
        // 4) closing punctuation starts the line: no space
        if ",.;:!?)]}%".contains(first) { out += b; return }
        if "([{/".contains(last) { out += b; return }
        out += " "
        out += b
    }

    private func trailingLetters<S: StringProtocol>(_ s: S) -> String {
        String(s.reversed().prefix { $0.isASCIILetter }.reversed())
    }

    private func leadingLetters<S: StringProtocol>(_ s: S) -> String {
        String(s.prefix { $0.isASCIILetter })
    }

    private func collapseSpaces(_ s: String) -> String {
        var out = String()
        out.reserveCapacity(s.utf8.count)
        var prevSpace = false
        for ch in s {
            if ch == " " {
                if !prevSpace { out.append(ch) }
                prevSpace = true
            } else {
                out.append(ch); prevSpace = false
            }
        }
        return out.trimmingCharacters(in: .whitespaces)
    }
}

extension Character {
    var isASCIILetter: Bool { isASCII && isLetter }
    var isCJK: Bool {
        guard let v = unicodeScalars.first?.value else { return false }
        return (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) || (0x3000...0x303F).contains(v)
            || (0xFF00...0xFFEF).contains(v) || (0x3040...0x30FF).contains(v) || (0xAC00...0xD7AF).contains(v)
    }
}
