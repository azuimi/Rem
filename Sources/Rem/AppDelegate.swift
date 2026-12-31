import AppKit
import ApplicationServices
import AVFoundation
import Carbon.HIToolbox
import RemCore

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    private let grabber = SelectionGrabber()
    private let engine = Engine.shared
    private var speech: AVSpeechSynthesizer?     // created on first use only (loading it costs ~0.2 s)
    private var panel: ResultPanel?
    private var tasks: [Module: StreamTask] = [:]
    private var llmText = ""
    private var lookupWord = ""                  // headword/phrase for "AI 例句"
    private var session = 0
    private var sessionCost = 0.0
    private var permissionTimer: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMainMenu()
        engine.load()
        setupStatusItem()
        registerHotKey()
        NotificationCenter.default.addObserver(forName: .remPauseHotKey, object: nil, queue: .main) { [weak self] _ in
            self?.hotKey = nil                    // while recording a new shortcut in the main panel
        }
        NotificationCenter.default.addObserver(forName: .remHotKeyChanged, object: nil, queue: .main) { [weak self] _ in
            self?.registerHotKey()
        }
        ensureAccessibility(prompt: true)
        if APIKeyStore.get() == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { MainPanelController.shared.show(.general) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.warmUp() }
        Log.debug("launched; dictionary \(engine.dict.map { "\($0.count) entries" } ?? "MISSING"), examples \(engine.examples.map { "\($0.count) lemmas" } ?? "MISSING")")
    }

    private func registerHotKey() {
        hotKey = nil
        let hk = Settings.hotKey
        hotKey = HotKey(keyCode: hk.keyCode, modifiers: hk.modifiers) { [weak self] in self?.hotKeyPressed() }
        if hotKey == nil {
            alert("快捷键 \(hk.display) 注册失败", "它可能已被其他程序占用，已恢复为 ⌘D。")
            Settings.hotKey = (UInt32(kVK_ANSI_D), UInt32(cmdKey), "⌘D")
            hotKey = HotKey(keyCode: UInt32(kVK_ANSI_D), modifiers: UInt32(cmdKey)) { [weak self] in self?.hotKeyPressed() }
        }
    }

    /// Pay one-time costs (dictionary pages, regex/ICU setup, panel creation, first glass render)
    /// before the first hotkey press.
    private func warmUp() {
        let t0 = DispatchTime.now()
        _ = engine.analyze("Deep Neural Net\nworks expen-\nditures [1, 2].")
        _ = wordCard("networks")
        let p = ensurePanel()
        p.prepare(near: NSEvent.mouseLocation)
        p.reset(source: "warm up")
        p.warmLayout()
        p.warmGlass()
        Log.debug("warm-up \(Int(ms(since: t0))) ms")
    }

    // MARK: - Hotkey → grab → clean → show → stream

    private func hotKeyPressed() {
        let t0 = DispatchTime.now()
        guard AXIsProcessTrusted() else {
            ensureAccessibility(prompt: true)
            let p = ensurePanel()
            p.prepare(near: NSEvent.mouseLocation)
            p.showMessage("划词需要“辅助功能”权限：系统设置 → 隐私与安全性 → 辅助功能 → 打开 Rem。", symbol: "lock")
            p.show(near: NSEvent.mouseLocation)
            return
        }
        engine.client.warmUp()                                // connect while we read the selection
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier == ProcessInfo.processInfo.processIdentifier { return }
        let panelHadFocus = panel?.isVisible == true && panel?.isKeyWindow == true
        panel?.dismiss()
        let grab: () -> Void = { [weak self] in
            self?.grabber.grab(from: front) { g in
                g?.endedAt = ms(since: t0)
                self?.didGrab(g, app: front?.localizedName ?? "?", t0: t0)
            }
        }
        // if our panel had keyboard focus, give it back to the reading app before sending ⌘C
        if panelHadFocus { DispatchQueue.main.asyncAfter(deadline: .now() + 0.03, execute: grab) } else { grab() }
    }

    private func didGrab(_ g: SelectionGrabber.Grab?, app: String, t0: DispatchTime) {
        session += 1
        let sid = session
        cancelTasks()
        sessionCost = 0
        let p = ensurePanel()
        p.prepare(near: NSEvent.mouseLocation)
        guard let g else {
            p.showMessage("没有检测到选中的文字", symbol: "text.cursor")
            p.show(near: NSEvent.mouseLocation)
            Log.debug("[\(app)] nothing selected (\(Int(ms(since: t0))) ms)")
            return
        }
        let a = engine.analyze(g.text)
        llmText = a.forModel
        let tClean = ms(since: t0)

        p.reset(source: a.cleaned)
        var translate = true
        var chips: [Module] = Module.autoRunnable.filter { !Settings.autoModules.contains($0) }
        switch a.kind {
        case .word(let w):
            lookupWord = w
            if let card = wordCard(w) {
                p.showWord(card)
                translate = Settings.translateSingleWords
                chips = translate ? [.examples] : [.translate, .examples]
            }
        case .phrase(let w):
            lookupWord = w
            if let card = wordCard(w) { p.showWord(card); chips = [.examples] }
        case .text:
            break
        }
        p.setChips(chips)
        let tBuild = ms(since: t0)
        p.show(near: NSEvent.mouseLocation)
        Log.debug("[\(app)] \(a.cleaned.count) chars | grab \(g.method.rawValue) \(Int(g.ms)) ms (\(g.detail)) | at \(Int(g.endedAt)) grabbed, \(Int(tClean)) cleaned, \(Int(tBuild)) built, \(Int(ms(since: t0))) shown")

        if translate {
            run(.translate, sid: sid, t0: t0)
            if case .text = a.kind {
                for m in Module.autoRunnable where Settings.autoModules.contains(m) { run(m, sid: sid, t0: t0) }
            }
        }
    }

    private func run(_ m: Module, sid: Int, t0: DispatchTime) {
        guard sid == session, tasks[m] == nil, let p = panel else { return }
        p.beginSection(m)
        guard let key = APIKeyStore.get() else { p.finish(m, error: APIError.noKey.localizedDescription); return }
        var first = true
        let input = m == .examples ? lookupWord : llmText
        let spec = RequestSpec.current(m)
        tasks[m] = engine.client.stream(spec: spec, text: input, apiKey: key, onDelta: { [weak self] delta in
            guard let self, self.session == sid else { return }
            if first {
                first = false
                Log.debug("\(m.rawValue) first token at \(Int(ms(since: t0))) ms")
            }
            p.append(m, delta)
        }, onFinish: { [weak self] result in
            guard let self, self.session == sid else { return }
            self.tasks[m] = nil
            switch result {
            case .success(let usage):
                if let u = usage {
                    CostTracker.add(u, model: spec.model)
                    self.sessionCost += Pricing.cost(u, at: Date(), model: spec.model)
                    Log.debug("\(m.rawValue) done at \(Int(ms(since: t0))) ms, tokens in \(u.promptTokens) (cached \(u.cacheHitTokens)) out \(u.completionTokens)")
                }
                p.finish(m, error: nil)
                if self.tasks.isEmpty { Log.debug(String(format: "selection cost ¥%.5f", self.sessionCost)) }
            case .failure(let e):
                Log.debug("\(m.rawValue) failed: \(e.localizedDescription)")
                p.finish(m, error: e.localizedDescription)
            }
        })
    }

    private func cancelTasks() {
        tasks.values.forEach { $0.cancel() }
        tasks.removeAll()
    }

    private func ensurePanel() -> ResultPanel {
        if let p = panel { return p }
        let p = ResultPanel()
        p.onRunModule = { [weak self] m in
            guard let self else { return }
            self.run(m, sid: self.session, t0: .now())
        }
        p.onSpeak = { [weak self] text in self?.speak(text) }
        p.onLookupWord = { [weak self] word in self?.wordCard(word) }
        p.onClose = { [weak self] in
            self?.cancelTasks()
            if self?.speech?.isSpeaking == true { self?.speech?.stopSpeaking(at: .immediate) }
        }
        panel = p
        return p
    }

    private func speak(_ text: String) {
        let synth = speech ?? AVSpeechSynthesizer()
        speech = synth
        if synth.isSpeaking { synth.stopSpeaking(at: .immediate); return }   // second click stops
        let u = AVSpeechUtterance(string: String(text.prefix(2000)))
        u.voice = AVSpeechSynthesisVoice(language: "en-US")
        synth.speak(u)
    }

    /// Dictionary card; inflected forms show their lemma ("networks" → network) plus a note.
    func wordCard(_ w: String) -> WordCard? {
        guard let d = engine.dict else { return nil }
        var entries = d.lookup(w)
        if entries.isEmpty, w.hasSuffix("'s") { entries = d.lookup(String(w.dropLast(2))) }
        guard let e = entries.first else { return nil }
        var note: String?
        if let lemma = e.lemma, let types = e.formTypes {
            let names = types.compactMap(Inflection.name).joined(separator: " / ")
            if !names.isEmpty { note = "\(e.word) 是 \(lemma) 的\(names)" }
        }
        var main = e
        let ownIsGood = !e.translation.isEmpty && (e.isCommon || !e.phonetic.isEmpty)
        if !ownIsGood, let lemma = e.lemma, let le = d.lookup(lemma).first { main = le }
        guard !main.translation.isEmpty else { return nil }

        let lemmaKey = main.word.lowercased()
        let forms = main.lemma == nil ? Inflection.forms(exchange: main.exchange) : []
        var highlight: Set<String> = [lemmaKey, w.lowercased()]
        forms.forEach { highlight.insert($0.form.lowercased()) }
        if let le = e.lemma { highlight.insert(le.lowercased()) }
        var exs = engine.examples?.examples(for: lemmaKey) ?? []      // Chinese already simplified at build time
        if exs.isEmpty, let le = e.lemma { exs = engine.examples?.examples(for: le) ?? [] }
        return WordCard(headword: main.word, phonetic: Phonetic.normalize(main.phonetic),
                        senses: main.translation.split(separator: "\n").map(String.init),
                        definitions: main.definition.split(separator: "\n").prefix(3).map(String.init),
                        forms: forms, tags: Inflection.tagNames(main.tag), note: note,
                        examples: exs, highlight: highlight)
    }

    // MARK: - Menu bar

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = StatusIcon.image()             // Rem's cat in its nightcap
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let open = NSMenuItem(title: "打开主面板", action: #selector(openMainPanel), keyEquivalent: ",")
        open.target = self
        menu.addItem(open)
        let job = PDFTranslator.shared
        let pdfTitle: String
        switch job.phase {
        case .running: pdfTitle = "PDF 翻译中 \(Int(job.percent))% · \(job.stage)"
        case .finished: pdfTitle = "PDF 翻译完成 · 查看结果"
        default: pdfTitle = "翻译 PDF"
        }
        let pdf = NSMenuItem(title: pdfTitle, action: #selector(openPDF), keyEquivalent: "")
        pdf.target = self
        menu.addItem(pdf)
        menu.addItem(.separator())

        let (yuan, calls) = CostTracker.today()
        let cost = NSMenuItem(title: String(format: "今日花费 ≈ ¥%.4f（%d 次）", yuan, calls), action: nil, keyEquivalent: "")
        cost.isEnabled = false
        menu.addItem(cost)
        if !AXIsProcessTrusted() {
            let ax = NSMenuItem(title: "⚠︎ 需要辅助功能权限（点击打开设置）", action: #selector(openAccessibilitySettings), keyEquivalent: "")
            ax.target = self
            menu.addItem(ax)
        }
        if APIKeyStore.get() == nil {
            let key = NSMenuItem(title: "⚠︎ 还没有设置 API Key", action: #selector(openMainPanel), keyEquivalent: "")
            key.target = self
            menu.addItem(key)
        }
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "退出 Rem", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func openMainPanel() { MainPanelController.shared.show() }
    @objc private func openPDF() { MainPanelController.shared.show(.pdf) }

    // MARK: - Accessibility permission

    private func ensureAccessibility(prompt: Bool) {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        guard !AXIsProcessTrustedWithOptions(opts), permissionTimer == nil else { return }
        // poll only while missing, then stop (no idle CPU afterwards)
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] t in
            if AXIsProcessTrusted() { t.invalidate(); self?.permissionTimer = nil; Log.debug("accessibility granted") }
        }
    }

    @objc private func openAccessibilitySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }

    // MARK: - Misc

    private func installMainMenu() {
        // Menu-bar apps have no visible main menu, but ⌘C / ⌘V / ⌘A / ⌘W in our windows need these.
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "退出 Rem", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        main.addItem(appItem)
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(NSMenuItem(title: "Undo", action: Selector(("undo:")), keyEquivalent: "z"))
        edit.addItem(NSMenuItem(title: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        edit.addItem(NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        edit.addItem(NSMenuItem(title: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        edit.addItem(NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editItem.submenu = edit
        main.addItem(editItem)
        let winItem = NSMenuItem()
        let win = NSMenu(title: "Window")
        win.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        winItem.submenu = win
        main.addItem(winItem)
        NSApp.mainMenu = main
    }

    private func alert(_ title: String, _ text: String) {
        NSApp.activate(ignoringOtherApps: true)
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.runModal()
    }
}
