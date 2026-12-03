import XCTest
@testable import RemCore

/// The real dictionary built by tools/build_dict.py (tests skip if it hasn't been built).
let dictPath = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("build/dict/ecdict.hcd").path

func loadDict() throws -> EcDict {
    guard FileManager.default.fileExists(atPath: dictPath) else { throw XCTSkip("dictionary not built") }
    return try EcDict(path: dictPath)
}

final class TextCleanerTests: XCTestCase {
    /// Exactly what Microsoft Edge 158 put on the clipboard for the DeepEclipse intro (2026-12-02).
    let edgeCopy = "The rising cost of computational and engineering expen\r\nditures associated with training massive Deep Neural Net\r\nworks (DNN) models has reached unprecedented levels\r\n[17,53,55,56]. Given that well-trained DNNs are invaluable\r\nassets for AI corporations, they face a growing threat from\r\nmodel embezzlement and unauthorized usage [15, 24, 65].\r\nConsequently, model copyright protection has become in\r\ncreasingly vital and studied, also by large corporations such\r\nas IBM [76], Google [1], and Microsoft [9,12]. "

    func testEdgeCopy() throws {
        let c = TextCleaner(lexicon: try loadDict())
        XCTAssertEqual(c.clean(edgeCopy),
            "The rising cost of computational and engineering expenditures associated with training massive Deep Neural Networks (DNN) models has reached unprecedented levels [17,53,55,56]. Given that well-trained DNNs are invaluable assets for AI corporations, they face a growing threat from model embezzlement and unauthorized usage [15, 24, 65]. Consequently, model copyright protection has become increasingly vital and studied, also by large corporations such as IBM [76], Google [1], and Microsoft [9,12].")
    }

    func testStripCitations() throws {
        let c = TextCleaner(lexicon: try loadDict())
        XCTAssertEqual(TextCleaner.stripCitations(c.clean(edgeCopy)),
            "The rising cost of computational and engineering expenditures associated with training massive Deep Neural Networks (DNN) models has reached unprecedented levels. Given that well-trained DNNs are invaluable assets for AI corporations, they face a growing threat from model embezzlement and unauthorized usage. Consequently, model copyright protection has become increasingly vital and studied, also by large corporations such as IBM, Google, and Microsoft.")
        XCTAssertEqual(TextCleaner.stripCitations("emerged [1, 4–6, 8–11, 13], aimed"), "emerged, aimed")
        XCTAssertEqual(TextCleaner.stripCitations("see Table [2] and x[i]"), "see Table and x[i]")
    }

    func testHyphenKept() throws {
        let c = TextCleaner(lexicon: try loadDict())
        XCTAssertEqual(c.clean("a state-of-the-\nart model with high\nperformance"), "a state-of-the-art model with high performance")
        XCTAssertEqual(c.clean("expen-\nditures"), "expenditures")
        XCTAssertEqual(c.clean("Neurocomput-\ning"), "Neurocomputing")
        XCTAssertEqual(c.clean("White-Box DNN-\nWatermarking Schemes"), "White-Box DNN-Watermarking Schemes")
        XCTAssertEqual(c.clean("water-\nmarking"), "watermarking")
    }

    func testEdgeStyleDecisions() throws {
        let c = TextCleaner(lexicon: try loadDict())
        XCTAssertTrue(c.shouldJoinDropped("Net", "works"))
        XCTAssertTrue(c.shouldJoinDropped("pre", "conditioner"))
        XCTAssertTrue(c.shouldJoinDropped("in", "creasingly"))
        XCTAssertFalse(c.shouldJoinDropped("invaluable", "assets"))
        XCTAssertFalse(c.shouldJoinDropped("on", "the"))
        XCTAssertFalse(c.shouldJoinDropped("for", "each"))
        XCTAssertFalse(c.shouldJoinDropped("is", "a"))
        XCTAssertEqual(c.clean("state-of-the\nart"), "state-of-the art")   // Edge lost the hyphen: readable
    }

    func testNormalization() throws {
        let c = TextCleaner(lexicon: try loadDict())
        XCTAssertEqual(c.clean("\u{FB01}nd the \u{FB02}ow"), "find the flow")
        XCTAssertEqual(c.clean("expen\u{00AD}\nditures"), "expenditures")
        XCTAssertEqual(c.clean("zero\u{200B}width\u{00A0}space"), "zerowidth space")
        XCTAssertEqual(c.clean("First paragraph\nline two.\n\n\nSecond one."), "First paragraph line two.\nSecond one.")
        XCTAssertEqual(c.clean("这是一段\n中文"), "这是一段中文")
        XCTAssertEqual(c.clean("  \n  "), "")
        XCTAssertEqual(c.clean("value\n, then"), "value, then")
    }
}

final class EcDictTests: XCTestCase {
    func testLookup() throws {
        let d = try loadDict()
        XCTAssertGreaterThan(d.count, 700_000)
        let net = try XCTUnwrap(d.lookup("network").first)
        XCTAssertEqual(net.word, "network")
        XCTAssertTrue(net.translation.hasPrefix("n. 网络"))
        XCTAssertTrue(net.isCommon)
        XCTAssertEqual(d.lookup("Networks").first?.lemma, "network")
        XCTAssertEqual(d.lookup("networks").first?.formTypes, "s3")
        XCTAssertTrue(d.lookup("qwzxv").isEmpty)
        XCTAssertFalse(d.lookup("take off").isEmpty)
        XCTAssertTrue(d.isCommonWord("watermarking"))          // via lemma "watermark"
        XCTAssertFalse(d.isCommonWord("counteractive"))
    }

    func testLookupSpeed() throws {
        let d = try loadDict()
        let words = ["network", "embezzlement", "watermarking", "the", "zygote", "nonexistentword"]
        let t0 = Date()
        for _ in 0..<2000 { for w in words { _ = d.lookup(w) } }
        let perLookup = Date().timeIntervalSince(t0) / 12000 * 1e6
        print("dictionary lookup: \(String(format: "%.2f", perLookup)) µs")
        XCTAssertLessThan(perLookup, 100)
    }
}

final class HTTPParsingTests: XCTestCase {
    func feedInPieces(_ raw: String, step: Int) throws -> [HTTPResponseParser.Event] {
        let p = HTTPResponseParser()
        let bytes = Array(raw.utf8)
        var events: [HTTPResponseParser.Event] = []
        var i = 0
        while i < bytes.count {
            events += try p.feed(Array(bytes[i..<min(i + step, bytes.count)]))
            i += step
        }
        return events
    }

    func body(_ events: [HTTPResponseParser.Event]) -> String {
        var b: [UInt8] = []
        for case .body(let x) in events { b += x }
        return String(decoding: b, as: UTF8.self)
    }

    func testChunked() throws {
        func chunk(_ s: String) -> String { String(s.utf8.count, radix: 16) + "\r\n" + s + "\r\n" }
        let raw = "HTTP/1.1 200 OK\r\nContent-Type: text/event-stream\r\nTransfer-Encoding: chunked\r\n\r\n"
            + chunk("data: a") + chunk("\n\ndata: {\"x\": \"中\"}\n\n") + "0\r\n\r\n"
        for step in [1, 2, 3, 7, 1000] {
            let ev = try feedInPieces(raw, step: step)
            guard case .head(let h) = ev.first else { return XCTFail("no head") }
            XCTAssertEqual(h.status, 200)
            XCTAssertTrue(h.keepAlive)
            XCTAssertEqual(ev.last, .end)
            XCTAssertEqual(body(ev), "data: a\n\ndata: {\"x\": \"中\"}\n\n", "step \(step)")
        }
    }

    func testContentLengthError() throws {
        let raw = "HTTP/1.1 401 Unauthorized\r\nContent-Length: 13\r\nConnection: close\r\n\r\n{\"error\":\"x\"}"
        let ev = try feedInPieces(raw, step: 5)
        guard case .head(let h) = ev.first else { return XCTFail("no head") }
        XCTAssertEqual(h.status, 401)
        XCTAssertFalse(h.keepAlive)
        XCTAssertEqual(body(ev), "{\"error\":\"x\"}")
        XCTAssertEqual(ev.last, .end)
    }

    func testSSE() {
        let p = SSEParser()
        let raw = ": keep-alive\r\n\r\ndata: {\"a\":1}\r\n\r\ndata: line1\ndata: line2\n\nevent: x\ndata: [DONE]\n\n"
        var out: [String] = []
        for b in raw.utf8 { out += p.feed([b]) }
        XCTAssertEqual(out, ["{\"a\":1}", "line1\nline2", "[DONE]"])
    }
}

final class PricingTests: XCTestCase {
    func date(_ s: String) -> Date { ISO8601DateFormatter().date(from: s)! }

    func testPeak() {
        XCTAssertTrue(Pricing.isPeak(date("2026-12-01T10:30:00+08:00")))    // Tuesday morning
        XCTAssertFalse(Pricing.isPeak(date("2026-12-01T13:00:00+08:00")))   // lunch
        XCTAssertTrue(Pricing.isPeak(date("2026-12-01T17:59:00+08:00")))
        XCTAssertFalse(Pricing.isPeak(date("2026-12-01T18:00:00+08:00")))
        XCTAssertFalse(Pricing.isPeak(date("2026-12-05T10:00:00+08:00")))   // Saturday
        XCTAssertEqual(Pricing.beijingDay(date("2026-12-01T23:30:00Z")), "2026-12-02")
    }

    func testCost() {
        let u = TokenUsage(promptTokens: 1000, completionTokens: 500, cacheHitTokens: 800, cacheMissTokens: 200)
        // off-peak: 800*0.02 + 200*1 + 500*4 = 2216 per 1M → 0.002216
        XCTAssertEqual(Pricing.cost(u, at: date("2026-12-01T20:00:00+08:00")), 0.002216, accuracy: 1e-9)
        XCTAssertEqual(Pricing.cost(u, at: date("2026-12-01T10:00:00+08:00")), 0.004432, accuracy: 1e-9)
        // pro, off-peak: (800*0.30 + 200*9 + 500*27) / 2 = 7770 per 1M
        XCTAssertEqual(Pricing.cost(u, at: date("2026-12-01T20:00:00+08:00"), model: "deepseek-v4-pro"), 0.00777, accuracy: 1e-9)
    }
}

final class SelectionKindTests: XCTestCase {
    func testClassify() {
        XCTAssertEqual(SelectionKind.classify("embezzlement,"), .word("embezzlement"))
        XCTAssertEqual(SelectionKind.classify(" “Networks” "), .word("Networks"))
        XCTAssertEqual(SelectionKind.classify("take off"), .phrase("take off"))
        XCTAssertEqual(SelectionKind.classify("state-of-the-art"), .word("state-of-the-art"))
        XCTAssertEqual(SelectionKind.classify("The rising cost of computational and engineering"), .text)
        XCTAssertEqual(SelectionKind.classify("DNN2"), .text)
        XCTAssertEqual(SelectionKind.classify("中文"), .text)
        XCTAssertEqual(SelectionKind.classify("one two three four five", maxPhraseWords: 5), .phrase("one two three four five"))
        XCTAssertEqual(SelectionKind.classify("take off", maxPhraseWords: 1), .text)
    }
}

final class WordCardDataTests: XCTestCase {
    func testPhonetic() {
        XCTAssertEqual(Phonetic.normalize("'netwә:k"), "ˈnetwəːk")
        XCTAssertEqual(Phonetic.normalize("in,ækti'veiʃәn"), "inˌæktiˈveiʃən")
    }

    func testForms() {
        let f = Inflection.forms(exchange: "s:networks/i:networking/d:networked/p:networked/3:networks")
        XCTAssertEqual(f.map(\.label), ["复数/三单", "过去式/过去分词", "现在分词"])
        XCTAssertEqual(f.map(\.form), ["networks", "networked", "networking"])
        XCTAssertTrue(Inflection.forms(exchange: "0:network/1:s3").isEmpty)
    }

    func testPartOfSpeech() {
        XCTAssertEqual(PartOfSpeech.split("n. 网络, 广播网").pos, "n.")
        XCTAssertEqual(PartOfSpeech.split("n. 网络, 广播网").text, "网络, 广播网")
        XCTAssertEqual(PartOfSpeech.split("a. 反对的").pos, "adj.")
        let d = PartOfSpeech.split("[计] 网络")
        XCTAssertEqual(d.pos, "计"); XCTAssertTrue(d.isDomain); XCTAssertEqual(d.text, "网络")
        XCTAssertNil(PartOfSpeech.split("拿掉, 取消").pos)
    }

    func testExamples() throws {
        let path = dictPath.replacingOccurrences(of: "ecdict.hcd", with: "examples.hcd")
        guard FileManager.default.fileExists(atPath: path) else { throw XCTSkip("examples not built") }
        let store = try ExampleStore(path: path)
        XCTAssertGreaterThan(store.count, 10_000)
        let ex = store.examples(for: "network")
        XCTAssertFalse(ex.isEmpty)
        XCTAssertTrue(ex.allSatisfy { $0.english.lowercased().contains("network") && !$0.chinese.isEmpty })
        XCTAssertTrue(store.examples(for: "qwzxv").isEmpty)
    }
}
