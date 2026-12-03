import AppKit
import Combine
import RemCore

/// Runs one whole-PDF translation at a time through pdf2zh_next (BabelDOC) and publishes progress.
/// The engine is a separate process: it only uses memory while a PDF is being translated.
/// A finished translation, shown under "最近翻译".
struct PDFRecord: Identifiable {
    let id: String
    let name: String
    let dual: URL?
    let mono: URL?
    let date: Date
    let cost: Double
    let pages: Int
}

final class PDFTranslator: ObservableObject {
    static let shared = PDFTranslator()

    enum Phase: Equatable { case idle, running, finished, failed, cancelled }

    struct Options {
        var pages = ""                 // "" = all, else "1-5,8"
        var output = "both"            // both | dual | mono
        var glossary = true
        var outputDir: URL
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var file: URL?
    @Published private(set) var percent: Double = 0
    @Published private(set) var stage = ""
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var dualURL: URL?
    @Published private(set) var monoURL: URL?
    @Published private(set) var costYuan: Double = 0
    @Published private(set) var message = ""
    @Published private(set) var history: [PDFRecord] = PDFTranslator.loadHistory()
    private var jobPages = 0

    private var process: Process?
    private var stdoutBuffer = Data()
    private var stderrTail: [String] = []
    private var startedAt = Date()
    private var timer: Timer?

    var isRunning: Bool { phase == .running }

    // MARK: - Engine discovery & estimates

    /// The Python interpreter of the installed pdf2zh_next (read from its launcher's shebang).
    static func enginePython() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        for launcher in ["\(home)/.local/bin/pdf2zh_next", "/opt/homebrew/bin/pdf2zh_next", "/usr/local/bin/pdf2zh_next"] {
            guard fm.isExecutableFile(atPath: launcher), let h = FileHandle(forReadingAtPath: launcher) else { continue }
            let head = String(decoding: h.readData(ofLength: 512), as: UTF8.self)
            try? h.close()
            guard head.hasPrefix("#!"), let first = head.split(separator: "\n").first else { continue }
            let py = first.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if fm.isExecutableFile(atPath: py) { return py }
        }
        return nil
    }

    static func pageCount(_ url: URL) -> Int { CGPDFDocument(url as CFURL)?.numberOfPages ?? 0 }

    /// Measured on an 18-page paper with deepseek-flash, thinking off, off-peak:
    /// ¥0.25 with the auto glossary, ¥0.14 without. Peak hours double; Pro ≈ 3.6×.
    static func estimate(pages: Int, glossary: Bool, model: String, at date: Date = Date()) -> Double {
        var y = Double(pages) * (glossary ? 0.0139 : 0.0078)
        if Pricing.isPeak(date) { y *= 2 }
        if model.contains("pro") { y *= 3.6 }
        return y
    }

    /// pdf2zh_next names V4 models with a "deepseek-v4-" prefix (needed for its thinking switch).
    static func engineModel(_ chatModel: String) -> String {
        chatModel.contains("pro") ? "deepseek-v4-pro" : "deepseek-v4-flash"
    }

    static func defaultOutputDir(for file: URL) -> URL {
        if let custom = Settings.pdfOutputDir { return URL(fileURLWithPath: custom) }
        let dir = file.deletingLastPathComponent()
        if FileManager.default.isWritableFile(atPath: dir.path) { return dir }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Downloads")
    }

    // MARK: - Run

    func start(_ url: URL, options: Options) {
        guard phase != .running else { return }
        reset(for: url)
        guard let python = Self.enginePython() else {
            return fail("没有找到 PDF 翻译引擎 pdf2zh_next。安装方法：在终端运行 uv tool install pdf2zh-next")
        }
        guard let key = APIKeyStore.get() else { return fail(APIError.noKey.localizedDescription) }
        guard let driver = Bundle.main.path(forResource: "rem_pdf", ofType: "py", inDirectory: "pdfbridge")
                ?? devBridgePath("rem_pdf.py") else { return fail("应用文件不完整：缺少 rem_pdf.py") }
        let bridgeDir = (driver as NSString).deletingLastPathComponent

        let total = Self.pageCount(url)
        jobPages = options.pages.isEmpty ? total : max(1, PDFPage.countPages(options.pages, total: total))
        let model = Self.engineModel(Settings.model)
        var args = [driver, url.path, options.outputDir.path, "--model", model]
        let pages = options.pages.replacingOccurrences(of: " ", with: "")
        if !pages.isEmpty { args += ["--pages", pages] }
        if options.output == "dual" { args.append("--no-mono") }
        if options.output == "mono" { args.append("--no-dual") }
        if !options.glossary { args.append("--no-glossary") }

        var env = ProcessInfo.processInfo.environment
        env["REM_DEEPSEEK_KEY"] = key                 // environment only: never visible in `ps` arguments
        env["PYTHONPATH"] = bridgeDir                 // loads sitecustomize.py (preferred DeepSeek address)
        env["PYTHONUNBUFFERED"] = "1"
        if let ip = Settings.lastGoodIP { env["REM_DEEPSEEK_IP"] = ip }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: python)
        p.arguments = args
        p.environment = env
        p.currentDirectoryURL = options.outputDir
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            DispatchQueue.main.async { self?.consumeStdout(data) }
        }
        err.fileHandleForReading.readabilityHandler = { [weak self] h in
            let text = String(decoding: h.availableData, as: UTF8.self)
            DispatchQueue.main.async { self?.consumeStderr(text) }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            err.fileHandleForReading.readabilityHandler = nil
            DispatchQueue.main.async { self?.processEnded(status: proc.terminationStatus) }
        }
        do {
            try p.run()
        } catch {
            return fail("无法启动翻译引擎：\(error.localizedDescription)")
        }
        process = p
        phase = .running
        stage = "准备"
        Log.debug("pdf start \(url.lastPathComponent) pid \(p.processIdentifier) model \(model) \(args.dropFirst(3).joined(separator: " "))")
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.elapsed = Date().timeIntervalSince(self.startedAt)
        }
    }

    func cancel() {
        guard let p = process, p.isRunning else { return }
        let pid = p.processIdentifier
        kill(-pid, SIGTERM)                           // the bridge leads its own process group
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if p.isRunning { kill(-pid, SIGKILL) } }
        phase = .cancelled
        stage = "已取消"
        stopTimer()
    }

    // MARK: - Output handling

    private func reset(for url: URL) {
        file = url
        percent = 0
        stage = ""
        elapsed = 0
        dualURL = nil
        monoURL = nil
        costYuan = 0
        message = ""
        stdoutBuffer.removeAll()
        stderrTail.removeAll()
        startedAt = Date()
    }

    private func consumeStdout(_ data: Data) {
        stdoutBuffer.append(data)
        while let nl = stdoutBuffer.firstIndex(of: 10) {
            let line = stdoutBuffer[stdoutBuffer.startIndex..<nl]
            stdoutBuffer.removeSubrange(stdoutBuffer.startIndex...nl)
            guard let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else { continue }
            handle(obj)
        }
    }

    private func consumeStderr(_ text: String) {
        for line in text.split(separator: "\n") where !line.trimmingCharacters(in: .whitespaces).isEmpty {
            stderrTail.append(String(line))
        }
        if stderrTail.count > 40 { stderrTail.removeFirst(stderrTail.count - 40) }
    }

    private func handle(_ ev: [String: Any]) {
        guard phase == .running else { return }
        switch ev["type"] as? String {
        case "progress":
            percent = min(100, (ev["percent"] as? Double) ?? percent)
            var s = Self.stageName(ev["stage"] as? String ?? "")
            if let cur = ev["current"] as? Int, let total = ev["total"] as? Int, total > 1,
               (ev["stage"] as? String) == "Translate Paragraphs" {
                s += " \(cur)/\(total)"
            }
            stage = s
        case "finish":
            dualURL = (ev["dual"] as? String).flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            monoURL = (ev["mono"] as? String).flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            elapsed = Date().timeIntervalSince(startedAt)       // wall time the user waited (engine start included)
            let usage = Self.usage(ev["usage"] as? [String: Any])
            costYuan = Pricing.cost(usage, at: Date(), model: (ev["model"] as? String) ?? "deepseek-v4-flash")
            CostTracker.add(yuan: costYuan)
            percent = 100
            stage = "完成"
            phase = .finished
            stopTimer()
            Log.debug(String(format: "pdf done in %.0f s, tokens in %d out %d, ¥%.4f", elapsed, usage.promptTokens, usage.completionTokens, costYuan))
            if let f = file {
                addHistory(PDFRecord(id: UUID().uuidString, name: f.lastPathComponent, dual: dualURL, mono: monoURL,
                                     date: Date(), cost: costYuan, pages: jobPages))
            }
            NSSound(named: "Glass")?.play()
            if !MainPanelController.shared.isVisible { MainPanelController.shared.show(.pdf) }
        case "error":
            fail((ev["message"] as? String) ?? "未知错误")
        default:
            break
        }
    }

    private func processEnded(status: Int32) {
        process = nil
        guard phase == .running else { return }
        let tail = stderrTail.suffix(6).joined(separator: "\n")
        fail(status == 0 ? "翻译引擎没有返回结果" : "翻译引擎异常退出（\(status)）\n\(tail)")
    }

    private func fail(_ msg: String) {
        message = msg
        phase = .failed
        stopTimer()
        Log.debug("pdf failed: \(msg)")
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - History (last 12 results, UserDefaults)

    private static func loadHistory() -> [PDFRecord] {
        let raw = UserDefaults.standard.array(forKey: "pdf.history") as? [[String: Any]] ?? []
        return raw.compactMap { d in
            guard let id = d["id"] as? String, let name = d["name"] as? String, let date = d["date"] as? Date else { return nil }
            return PDFRecord(id: id, name: name,
                             dual: (d["dual"] as? String).map { URL(fileURLWithPath: $0) },
                             mono: (d["mono"] as? String).map { URL(fileURLWithPath: $0) },
                             date: date, cost: d["cost"] as? Double ?? 0, pages: d["pages"] as? Int ?? 0)
        }
    }

    private func addHistory(_ r: PDFRecord) {
        history.insert(r, at: 0)
        if history.count > 12 { history.removeLast(history.count - 12) }
        let raw: [[String: Any]] = history.map { r in
            var d: [String: Any] = ["id": r.id, "name": r.name, "date": r.date, "cost": r.cost, "pages": r.pages]
            if let u = r.dual { d["dual"] = u.path }
            if let u = r.mono { d["mono"] = u.path }
            return d
        }
        UserDefaults.standard.set(raw, forKey: "pdf.history")
    }

    private static func usage(_ u: [String: Any]?) -> TokenUsage {
        var t = TokenUsage()
        for part in ["main", "term"] {
            guard let m = u?[part] as? [String: Any] else { continue }
            let prompt = m["prompt"] as? Int ?? 0, hit = m["cache_hit_prompt"] as? Int ?? 0
            t.promptTokens += prompt
            t.cacheHitTokens += hit
            t.cacheMissTokens += max(0, prompt - hit)
            t.completionTokens += m["completion"] as? Int ?? 0
        }
        return t
    }

    private static func stageName(_ s: String) -> String {
        let map = [
            "Parse PDF and Create Intermediate Representation": "解析 PDF", "DetectScannedFile": "检测扫描件",
            "Parse Page Layout": "识别版面", "Parse Paragraphs": "识别段落", "Parse Formulas and Styles": "识别公式与样式",
            "Automatic Term Extraction": "提取术语", "Translate Paragraphs": "翻译段落", "Typesetting": "排版",
            "Add Fonts": "嵌入字体", "Generate drawing instructions": "生成页面", "Subset font": "精简字体",
            "Save PDF": "保存 PDF",
        ]
        return map[s] ?? s
    }

    /// When running from the source tree (swift run), use Resources/pdfbridge directly.
    private func devBridgePath(_ name: String) -> String? {
        let p = FileManager.default.currentDirectoryPath + "/Resources/pdfbridge/\(name)"
        return FileManager.default.fileExists(atPath: p) ? p : nil
    }
}
