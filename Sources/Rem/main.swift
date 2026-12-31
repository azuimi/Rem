import AppKit
import Combine
import RemCore

// Command-line helpers (for setup and testing without the UI):
//   Rem --import-key            read the API key from stdin and store it in the keychain
//   Rem --clean                 clean text from stdin (as the app would) and print it
//   Rem --lookup WORD           print the dictionary card
//   Rem --translate [MODULE] [--repeat N]   stream a request for stdin text, print timings
//   Rem --snapshot OUT.png      render a sample result panel to a PNG
let args = CommandLine.arguments

func readStdin() -> String {
    String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self)
}

if args.contains("--import-key") {
    let key = readStdin().trimmingCharacters(in: .whitespacesAndNewlines)
    print(APIKeyStore.set(key) ? "saved to keychain (\(key.prefix(5))…)" : "failed")
    exit(0)
}

if args.contains("--delete-key") {
    print(APIKeyStore.delete() ? "deleted from keychain" : "nothing to delete")
    exit(0)
}

if args.contains("--clean") {
    let dict = try? EcDict(path: Resources.dictPath)
    let c = TextCleaner(lexicon: dict.map { $0 as Lexicon } ?? NoLexicon())
    let t0 = DispatchTime.now()
    let out = c.clean(readStdin())
    let t = ms(since: t0)
    print(out)
    print("--- for the model (citations removed):")
    print(TextCleaner.stripCitations(out))
    print(String(format: "--- %.2f ms", t))
    exit(0)
}

if let i = args.firstIndex(of: "--lookup"), i + 1 < args.count {
    guard let d = try? EcDict(path: Resources.dictPath) else { print("dictionary missing"); exit(1) }
    let t0 = DispatchTime.now()
    let entries = d.lookup(args[i + 1])
    print(String(format: "lookup %.3f ms", ms(since: t0)))
    for e in entries { print(e) }
    exit(0)
}

if let i = args.firstIndex(of: "--translate") {
    let module = (i + 1 < args.count ? Module(rawValue: args[i + 1]) : nil) ?? .translate
    let repeats = args.firstIndex(of: "--repeat").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 1
    guard let key = APIKeyStore.get() else { print("no API key in keychain"); exit(1) }
    let text = readStdin()
    let client = DeepSeekClient()
    func go(_ n: Int) {
        let t0 = DispatchTime.now()
        var first: Double?
        client.warmUp()
        _ = client.stream(spec: RequestSpec.current(module), text: text, apiKey: key, onDelta: { d in
            if first == nil { first = ms(since: t0) }
            FileHandle.standardOutput.write(Data(d.utf8))
        }, onFinish: { r in
            print("")
            switch r {
            case .success(let u):
                let cost = u.map { Pricing.cost($0, at: Date()) } ?? 0
                print(String(format: "--- run %d: first token %.0f ms, total %.0f ms, tokens in %d (cache hit %d) out %d, ¥%.5f",
                             n, first ?? -1, ms(since: t0), u?.promptTokens ?? 0, u?.cacheHitTokens ?? 0, u?.completionTokens ?? 0, cost))
            case .failure(let e):
                print("--- run \(n) failed: \(e.localizedDescription)")
            }
            if n < repeats { go(n + 1) } else { exit(0) }
        })
    }
    go(1)
    dispatchMain()
}

if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let p = ResultPanel()
    p.prepare(near: NSPoint(x: 200, y: 800))
    p.appearance = NSAppearance(named: args.contains("--dark") ? .darkAqua : .aqua)
    if let w = args.firstIndex(of: "--word").map({ args[$0 + 1] }) {
        let d = AppDelegate()
        Engine.shared.load()
        p.reset(source: w)
        if let card = d.wordCard(w) { p.showWord(card) }
        p.setChips([.translate, .examples])
    } else {
        p.reset(source: "The rising cost of computational and engineering expenditures associated with training massive Deep Neural Networks (DNN) models has reached unprecedented levels [17,53,55,56]. Given that well-trained DNNs are invaluable assets for AI corporations, they face a growing threat from model embezzlement and unauthorized usage [15, 24, 65].")
        p.beginSection(.translate)
        p.append(.translate, "训练大规模深度神经网络（DNN）模型所涉及的计算与工程开支不断攀升，已达到前所未有的水平。鉴于训练有素的 DNN 是人工智能企业的宝贵资产，它们正日益面临模型盗用和未经授权使用的威胁。")
        p.finish(.translate, error: nil)
        if args.contains("--terms") {
            p.beginSection(.terms)
            p.append(.terms, "**DNN（深度神经网络）** — 由多层神经元组成的机器学习模型，这里指需要大量算力训练的大模型。\n**模型盗用（model embezzlement）** — 未经授权复制或使用他人训练好的模型。")
            p.finish(.terms, error: nil)
        } else {
            p.setChips([.terms])
        }
    }
    let hold = args.contains("--hold")
    p.show(near: NSPoint(x: 200, y: 800), takeFocus: !hold)
    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
    if hold {   // keep it on screen so it can be captured for real (vibrancy, font smoothing)
        let top = (NSScreen.screens.first?.frame.height ?? 0) - p.frame.maxY
        print("rect \(Int(p.frame.minX)),\(Int(top)),\(Int(p.frame.width)),\(Int(p.frame.height))")
        fflush(stdout)
        RunLoop.current.run(until: Date().addingTimeInterval(2.5))
        exit(0)
    }
    if let v = p.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
        print("saved \(args[i + 1]) \(Int(v.bounds.width))×\(Int(v.bounds.height))")
    }
    exit(0)
}

if let i = args.firstIndex(of: "--translate-pdf"), i + 1 < args.count {
    // headless test of the PDF pipeline: Rem --translate-pdf FILE [--pages P]
    let url = URL(fileURLWithPath: args[i + 1])
    let pages = args.firstIndex(of: "--pages").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? ""
    let job = PDFTranslator.shared
    var lastLine = ""
    let sub = job.objectWillChange.sink { _ in
        DispatchQueue.main.async {
            let line = "\(job.phase) \(Int(job.percent))% \(job.stage)"
            if line != lastLine { print(line); lastLine = line }
            switch job.phase {
            case .finished:
                print("dual: \(job.dualURL?.path ?? "-")\nmono: \(job.monoURL?.path ?? "-")")
                print(String(format: "elapsed %.0f s, cost ¥%.4f", job.elapsed, job.costYuan))
                exit(0)
            case .failed: print("FAILED: \(job.message)"); exit(1)
            default: break
            }
        }
    }
    job.start(url, options: .init(pages: pages, output: "both", glossary: Settings.pdfGlossary,
                                  outputDir: FileManager.default.temporaryDirectory))
    _ = sub
    NSApplication.shared.run()
}

if let i = args.firstIndex(of: "--render-word"), i + 2 < args.count {
    // offscreen check of click-a-word: Rem --render-word WORD OUT.png (nothing is shown on screen)
    _ = NSApplication.shared
    Engine.shared.load()
    let target = args[i + 1]
    let text = "Machine learning increasingly accelerates iterative solvers for large sparse linear systems by selecting solver configurations, supplying preconditioning actions, optimizing internal multilevel or factorization components."
    let tv = WordTextView(width: 420)
    let para = NSMutableParagraphStyle(); para.lineSpacing = 3
    tv.setText(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 14, weight: .medium),
                                                              .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: para]))
    tv.maxLines = 3
    let ns = text as NSString
    let r = ns.range(of: target)
    tv.frame = NSRect(x: 0, y: 0, width: 420, height: tv.intrinsicContentSize.height)
    let center = NSPoint(x: tv.rect(for: r).midX, y: tv.rect(for: r).midY)
    let hit = tv.word(at: center)
    print("hit-test at '\(target)': \(hit.map { "\($0.0) \(NSStringFromRange($0.1))" } ?? "nil"); empty space: \(tv.word(at: NSPoint(x: 419, y: tv.frame.height - 2)) == nil ? "nil ✓" : "word ✗")")
    tv.setHover(r)
    tv.mark(r)
    let d = AppDelegate()
    let card = hit.flatMap { d.wordCard($0.0) }
    let pop = WordPopoverView(card: card, word: target, typo: Typography(lowDensity: true)) { _ in }
    if let index = args.firstIndex(of: "--probe-definition"), index + 1 < args.count {
        func findText(_ view: NSView) -> WordTextView? {
            if let text = view as? WordTextView { return text }
            return view.subviews.compactMap(findText).first
        }
        let probe = args[index + 1]
        guard let english = findText(pop) else { exit(1) }
        english.setFrameSize(NSSize(width: 300, height: english.intrinsicContentSize.height))
        let range = (english.string as NSString).range(of: probe)
        guard range.location != NSNotFound else { exit(1) }
        let box = english.rect(for: range)
        guard let (found, _) = english.word(at: NSPoint(x: box.midX, y: box.midY)),
              found == probe, let next = d.wordCard(found) else { exit(1) }
        print("definition lookup: \(found) → \(next.definitions)")
        english.setHover(range)
    }
    let popSize = pop.fittingSize
    let canvas = NSView(frame: NSRect(x: 0, y: 0, width: max(460, popSize.width + 40), height: tv.frame.height + popSize.height + 60))
    canvas.wantsLayer = true
    canvas.layer?.backgroundColor = NSColor.white.cgColor
    tv.frame.origin = NSPoint(x: 20, y: canvas.frame.height - tv.frame.height - 20)
    pop.frame = NSRect(x: 20, y: 20, width: popSize.width, height: popSize.height)
    pop.wantsLayer = true
    pop.layer?.backgroundColor = NSColor(white: 0.97, alpha: 1).cgColor
    pop.layer?.cornerRadius = 10
    canvas.addSubview(tv)
    canvas.addSubview(pop)
    let win = NSWindow(contentRect: canvas.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    win.appearance = NSAppearance(named: .aqua)
    win.contentView = canvas
    canvas.layoutSubtreeIfNeeded()
    if let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) {
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 2]))
    }
    print("card: \(card?.headword ?? "none"), senses \(card?.senses.count ?? 0)")
    exit(0)
}

if let i = args.firstIndex(of: "--main-panel"), i + 1 < args.count {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    Engine.shared.load()
    MainPanelController.shared.show(MainTab(rawValue: args[i + 1]) ?? .general)
    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
        if let w = NSApp.windows.first(where: { $0.title == "Rem" }) {
            let top = (NSScreen.screens.first?.frame.height ?? 0) - w.frame.maxY
            print("rect \(Int(w.frame.minX)),\(Int(top)),\(Int(w.frame.width)),\(Int(w.frame.height))")
            print("window \(w.windowNumber)")       // screencapture -l <id> grabs only this window
            print(String(format: "memory %.0f MB", memoryFootprintMB()))
            fflush(stdout)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { exit(0) }
    }
    app.run()
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
