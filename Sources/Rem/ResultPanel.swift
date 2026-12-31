import AppKit
import RemCore

/// Everything the dictionary view shows.
struct WordCard {
    let headword: String
    let phonetic: String
    let senses: [String]
    let definitions: [String]
    let forms: [(label: String, form: String)]
    let tags: [String]
    let note: String?
    let examples: [ExampleStore.Example]
    /// Lowercased word forms to highlight in the examples.
    let highlight: Set<String>
}

/// Floating, non-activating Liquid Glass panel. The app you're reading in stays active and keeps its
/// selection; Esc or a click elsewhere closes it (unless pinned). Typography-first layout: no inner
/// boxes, hierarchy comes from size, weight, color and spacing.
final class ResultPanel: NSPanel, NSWindowDelegate, NSPopoverDelegate {
    static let width: CGFloat = 468
    private static let hPad: CGFloat = 22
    private static let inner = width - 2 * hPad
    private static let topPad: CGFloat = 18
    private static let barHeight: CGFloat = 28

    var onRunModule: ((Module) -> Void)?
    var onSpeak: ((String) -> Void)?
    /// Dictionary card for a word clicked in the original text.
    var onLookupWord: ((String) -> WordCard?)?
    var onClose: (() -> Void)?

    private var typo = Typography()
    private let root = AppearanceView()
    private let stack = NSStackView()
    private let chipsRow = UI.hstack([], spacing: 14)
    private var speakButton: HoverButton!
    private var copyButton: HoverButton!
    private var pinButton: HoverButton!

    // content
    private var sourceText = ""
    private var sourceBlock: NSView?
    private var sourceLabel: WordTextView?
    private var wordPopover: NSPopover?
    private var wordBlock: NSView?
    private var wordCopyText: String?
    private var messageBlock: NSView?
    private var sections: [Module: Section] = [:]
    private var chips: [Module] = []

    private var pinned = false
    private var anchor = NSPoint.zero
    private var visibleFrame = NSRect.zero
    private var maxHeight: CGFloat = 640
    private var clickMonitor: Any?
    private var renderScheduled = false
    private var settingFrame = false

    private final class Section {
        let module: Module
        let view: NSStackView
        let body: NSTextField
        var raw = ""
        var dirty = false
        var streaming = false
        init(module: Module, view: NSStackView, body: NSTextField) {
            self.module = module
            self.view = view
            self.body = body
        }
    }

    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: Self.width, height: 160),
                   styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isMovableByWindowBackground = true
        delegate = self
        build()
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func cancelOperation(_ sender: Any?) { dismiss() }

    // MARK: - Building

    private func build() {
        root.autoresizingMask = [.width, .height]
        // Clip the whole backdrop, including the system glass rim, before AppKit
        // derives the window shadow from the composited alpha.
        let radius: CGFloat = 22
        let host = NSView(frame: contentLayoutRect)
        host.wantsLayer = true
        host.layer?.cornerRadius = radius
        host.layer?.cornerCurve = .continuous
        host.layer?.masksToBounds = true
        let glass = Glass.surface(content: root, cornerRadius: radius)
        glass.frame = host.bounds
        glass.autoresizingMask = [.width, .height]
        host.addSubview(glass)
        contentView = host
        root.onAppearanceChange = { [weak glass] dark in if let glass { Glass.updateTint(glass, dark: dark) } }

        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let doc = FlippedView()
        doc.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = doc

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        doc.addSubview(stack)

        speakButton = HoverButton(symbol: "speaker.wave.2", tip: "朗读", target: self, action: #selector(speakClicked))
        copyButton = HoverButton(symbol: "square.on.square", tip: "复制", target: self, action: #selector(copyClicked))
        pinButton = HoverButton(symbol: "pin", tip: "固定（点别处不关闭）", target: self, action: #selector(togglePin))
        let bar = UI.hstack([chipsRow, UI.spacer(), speakButton, copyButton, pinButton], spacing: 16)
        bar.translatesAutoresizingMaskIntoConstraints = false

        root.addSubview(scroll)
        root.addSubview(bar)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: root.topAnchor, constant: Self.topPad),
            scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -8),
            bar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: Self.hPad),
            bar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -18),
            bar.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -12),
            bar.heightAnchor.constraint(equalToConstant: Self.barHeight),
            doc.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            doc.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            doc.widthAnchor.constraint(equalToConstant: Self.width),
            stack.topAnchor.constraint(equalTo: doc.topAnchor),
            stack.leadingAnchor.constraint(equalTo: doc.leadingAnchor, constant: Self.hPad),
            stack.widthAnchor.constraint(equalToConstant: Self.inner),
            stack.bottomAnchor.constraint(equalTo: doc.bottomAnchor),
        ])
    }

    // MARK: - Content API

    /// Pick the screen (and its pixel density) before building content for it.
    func prepare(near point: NSPoint) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        typo = Typography(lowDensity: (screen?.backingScaleFactor ?? 2) < 2)
    }

    /// Clear everything for a new selection (no layout until show()).
    func reset(source: String?) {
        wordPopover?.close()
        wordBlock = nil
        wordCopyText = nil
        messageBlock = nil
        sections.removeAll()
        chips = []
        sourceText = source ?? ""
        sourceBlock = nil
        sourceLabel = nil
        if !sourceText.isEmpty { buildSource() }
        speakButton.isHidden = sourceText.isEmpty
        copyButton.isHidden = true
        sync()
    }

    private func buildSource() {
        let label = WordTextView(width: Self.inner)            // click a word → dictionary popover
        label.setText(Self.paragraph(sourceText, font: typo.font(14), color: .secondaryLabelColor, lineSpacing: 3))
        label.maxLines = 3
        label.onWordClick = { [weak self, weak label] word, rect in
            guard let self, let label else { return }
            self.showWordPopover(word, rect: rect, in: label)
        }
        var views: [NSView] = [label]
        if sourceText.count > 220 {
            let more = HoverButton(symbol: "chevron.down", title: "展开原文", tip: "展开原文", size: 10,
                                   target: self, action: #selector(toggleExpand(_:)))
            more.font = typo.font(12, .medium)
            more.normalTint = .tertiaryLabelColor
            views.append(more)
        }
        sourceLabel = label
        sourceBlock = UI.vstack(views, spacing: 6)
    }

    func showMessage(_ text: String, symbol: String = "exclamationmark.circle") {
        reset(source: nil)
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 15, weight: .medium)) ?? NSImage())
        icon.contentTintColor = .secondaryLabelColor
        let label = UI.text(text, font: typo.font(15), color: .secondaryLabelColor, width: Self.inner - 26)
        messageBlock = UI.hstack([icon, label], spacing: 10, align: .firstBaseline)
        speakButton.isHidden = true
        sync()
        relayoutIfVisible()
    }

    func showWord(_ w: WordCard) {
        var views: [NSView] = []

        // headword + phonetic
        let head = UI.label(w.headword, font: .systemFont(ofSize: 30, weight: .semibold), color: .labelColor)
        head.isSelectable = true
        views.append(head)
        var line2: [NSView] = []
        if !w.phonetic.isEmpty {
            line2.append(UI.label("/\(w.phonetic)/", font: typo.font(15), color: .secondaryLabelColor))
        }
        if let note = w.note { line2.append(UI.label(note, font: typo.font(13), color: .tertiaryLabelColor)) }
        if !line2.isEmpty { views.append(UI.hstack(line2, spacing: 12, align: .firstBaseline)) }

        // senses: POS column + meaning
        let parsed = w.senses.map(PartOfSpeech.split)
        let posFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
        let posWidth = ceil(parsed.compactMap(\.pos).map { ($0 as NSString).size(withAttributes: [.font: posFont]).width }.max() ?? 0) + 10
        var senseViews: [NSView] = []
        for p in parsed {
            let meaning = UI.text(p.text, font: typo.font(16), width: Self.inner - (p.pos == nil ? 0 : posWidth))
            if let pos = p.pos {
                let tag = UI.label(pos, font: p.isDomain ? typo.font(12, .medium) : posFont,
                                   color: p.isDomain ? .tertiaryLabelColor : UI.accent)
                tag.widthAnchor.constraint(equalToConstant: posWidth).isActive = true
                senseViews.append(UI.hstack([tag, meaning], spacing: 0, align: .firstBaseline))
            } else {
                senseViews.append(meaning)
            }
        }
        let senses = UI.vstack(senseViews, spacing: 7)
        views.append(senses)
        if !w.definitions.isEmpty {
            let english = WordTextView.definitions(w.definitions, width: Self.inner, font: typo.font(14))
            english.onWordClick = { [weak self, weak english] word, rect in
                guard let english else { return }
                self?.showWordPopover(word, rect: rect, in: english)
            }
            views.append(english)
        }

        // forms + exam tags
        var meta: [NSView] = []
        if !w.forms.isEmpty {
            let s = NSMutableAttributedString()
            for (i, f) in w.forms.enumerated() {
                if i > 0 { s.append(NSAttributedString(string: "    ")) }
                // word joiners/no-break space keep "现在分词 networking" together (CJK may break anywhere)
                let label = f.label.map(String.init).joined(separator: "\u{2060}")
                s.append(NSAttributedString(string: label + "\u{00A0}", attributes: [.foregroundColor: NSColor.tertiaryLabelColor]))
                s.append(NSAttributedString(string: f.form, attributes: [.foregroundColor: NSColor.secondaryLabelColor]))
            }
            s.addAttribute(.font, value: typo.font(13), range: NSRange(location: 0, length: s.length))
            let l = UI.text(font: typo.font(13), width: Self.inner)
            l.attributedStringValue = s
            meta.append(l)
        }
        if !w.tags.isEmpty {
            meta.append(UI.label(w.tags.joined(separator: "  ·  "), font: typo.font(12, .medium), color: .tertiaryLabelColor))
        }
        if !meta.isEmpty { views.append(UI.vstack(meta, spacing: 5)) }

        // examples with a quote bar
        if !w.examples.isEmpty {
            var exViews: [NSView] = []
            for ex in w.examples {
                let en = UI.text(font: typo.font(15), width: Self.inner - 14)
                en.attributedStringValue = highlighted(ex.english, words: w.highlight)
                let zh = UI.text(ex.chinese, font: typo.font(14), color: .secondaryLabelColor, width: Self.inner - 14)
                let text = UI.vstack([en, zh], spacing: 3)
                let bar = BarView(color: UI.accent.withAlphaComponent(0.55))
                bar.widthAnchor.constraint(equalToConstant: 3).isActive = true
                let row = UI.hstack([bar, text], spacing: 11, align: .top)
                bar.heightAnchor.constraint(equalTo: text.heightAnchor).isActive = true
                exViews.append(row)
            }
            exViews.append(UI.label("例句来自 Tatoeba", font: .systemFont(ofSize: 11), color: .tertiaryLabelColor))
            views.append(UI.vstack(exViews, spacing: 12))
        }

        let block = UI.vstack(views, spacing: 12)
        block.setCustomSpacing(4, after: head)
        wordBlock = block
        sourceText = w.headword
        sourceBlock = nil
        wordCopyText = ([w.headword + (w.phonetic.isEmpty ? "" : "  /\(w.phonetic)/")] + w.senses + w.definitions).joined(separator: "\n")
        speakButton.isHidden = false
        copyButton.isHidden = false
        sync()
        relayoutIfVisible()
    }

    /// Optional actions shown at the bottom left.
    func setChips(_ modules: [Module]) {
        chips = modules
        sync()
    }

    func beginSection(_ m: Module) {
        let s = section(m)
        s.raw = ""
        s.streaming = true
        s.body.attributedStringValue = NSAttributedString(string: "···", attributes: [.font: typo.font(17, .semibold), .foregroundColor: NSColor.tertiaryLabelColor])
        chips.removeAll { $0 == m }
        sync()
        relayoutIfVisible()
    }

    func append(_ m: Module, _ delta: String) {
        guard let s = sections[m] else { return }
        s.raw += delta
        s.dirty = true
        scheduleRender()
    }

    func finish(_ m: Module, error: String?) {
        guard let s = sections[m] else { return }
        s.streaming = false
        if let error {
            s.raw += s.raw.isEmpty ? "⚠︎ \(error)" : "\n\n⚠︎ \(error)"
            if !chips.contains(m) { chips.append(m) }        // allow retry
        }
        if m == .translate && error == nil { copyButton.isHidden = s.raw.isEmpty }
        s.dirty = true
        sync()
        render()
    }

    private func bodySize(_ m: Module) -> CGFloat { m == .translate ? 17 : 15 }

    private func section(_ m: Module) -> Section {
        if let s = sections[m] { return s }
        let body = UI.text(font: typo.font(bodySize(m)), width: Self.inner)
        var views: [NSView] = []
        if m != .translate {     // the translation needs no title; extras get a small caption
            let cap = UI.hstack([
                NSImageView(image: NSImage(systemSymbolName: m.symbol, accessibilityDescription: nil)?
                    .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold)) ?? NSImage()),
                UI.label(m.chipTitle, font: .systemFont(ofSize: 12, weight: .semibold), color: .secondaryLabelColor),
            ], spacing: 5)
            (cap.arrangedSubviews[0] as? NSImageView)?.contentTintColor = .secondaryLabelColor
            views.append(cap)
        }
        views.append(body)
        let s = Section(module: m, view: UI.vstack(views, spacing: 8), body: body)
        sections[m] = s
        return s
    }

    /// Put the visible blocks into the stack in a fixed order (hairline after the source).
    private func sync() {
        var views: [NSView] = []
        if let s = sourceBlock {
            views.append(s)
            if !sections.isEmpty { views.append(hairline()) }
        }
        if let w = wordBlock {
            views.append(w)
            if !sections.isEmpty { views.append(hairline()) }
        }
        if let m = messageBlock { views.append(m) }
        for m in Module.allCases { if let s = sections[m] { views.append(s.view) } }
        stack.arrangedSubviews.forEach { stack.removeArrangedSubview($0); $0.removeFromSuperview() }
        views.forEach(stack.addArrangedSubview)

        chipsRow.setViews(chips.map { m -> NSView in
            let b = HoverButton(symbol: m.symbol, title: m.chipTitle, tip: m.chipTitle, size: 11,
                                target: self, action: #selector(chipClicked(_:)))
            b.font = typo.font(12.5, .medium)
            b.identifier = NSUserInterfaceItemIdentifier(m.rawValue)
            b.normalTint = .secondaryLabelColor
            b.hoverTint = UI.accent
            return b
        }, in: .leading)
    }

    private func hairline() -> NSView {
        let line = BarView(color: UI.hairline)
        line.heightAnchor.constraint(equalToConstant: 1).isActive = true
        line.widthAnchor.constraint(equalToConstant: Self.inner).isActive = true
        return line
    }

    private func highlighted(_ text: String, words: Set<String>) -> NSAttributedString {
        let font = typo.font(15)
        let s = NSMutableAttributedString(attributedString: Self.paragraph(text, font: font, color: .labelColor, lineSpacing: 2))
        let ns = text as NSString
        let re = try? NSRegularExpression(pattern: "[A-Za-z]+(?:-[A-Za-z]+)*")
        re?.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let r = m?.range, words.contains(ns.substring(with: r).lowercased()) else { return }
            s.addAttributes([.font: NSFont.systemFont(ofSize: 15, weight: .semibold), .foregroundColor: UI.accent], range: r)
        }
        return s
    }

    private static func paragraph(_ text: String, font: NSFont, color: NSColor, lineSpacing: CGFloat) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = lineSpacing
        return NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
    }

    // MARK: - Rendering (streamed text re-rendered at most ~25×/s)

    private func scheduleRender() {
        guard !renderScheduled else { return }
        renderScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self] in self?.render() }
    }

    private func render() {
        renderScheduled = false
        var changed = false
        for s in sections.values where s.dirty {
            s.dirty = false
            changed = true
            let size = bodySize(s.module)
            s.body.attributedStringValue = markdown(s.raw, size: size, lineSpacing: s.module == .translate ? 5 : 4)
        }
        if changed { relayoutIfVisible() }
    }

    /// Inline Markdown (**bold**, *italic*, `code`) with line breaks preserved.
    private func markdown(_ text: String, size: CGFloat, lineSpacing: CGFloat) -> NSAttributedString {
        let font = typo.font(size)
        let base: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                          failurePolicy: .returnPartiallyParsedIfPossible)
        let out: NSMutableAttributedString
        if let parsed = try? AttributedString(markdown: text, options: opts) {
            out = NSMutableAttributedString(parsed)
        } else {
            out = NSMutableAttributedString(string: text)
        }
        let all = NSRange(location: 0, length: out.length)
        out.addAttributes(base, range: all)
        out.enumerateAttribute(.inlinePresentationIntent, in: all) { value, range, _ in
            let raw = (value as? NSNumber)?.uintValue ?? (value as? InlinePresentationIntent)?.rawValue ?? 0
            let intent = InlinePresentationIntent(rawValue: raw)
            if intent.contains(.code) {
                out.addAttribute(.font, value: NSFont.monospacedSystemFont(ofSize: size - 1, weight: .regular), range: range)
            } else if intent.contains(.stronglyEmphasized) {
                out.addAttribute(.font, value: NSFont.systemFont(ofSize: size, weight: .semibold), range: range)
            } else if intent.contains(.emphasized) {
                out.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask), range: range)
            }
        }
        let para = NSMutableParagraphStyle()
        para.lineSpacing = lineSpacing
        out.addAttribute(.paragraphStyle, value: para, range: all)
        return out
    }

    // MARK: - Showing / sizing

    func show(near point: NSPoint, takeFocus: Bool = true) {
        let screen = NSScreen.screens.first { NSMouseInRect(point, $0.frame, false) } ?? NSScreen.main
        visibleFrame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        maxHeight = min(660, visibleFrame.height * 0.8)
        var x = point.x + 14
        if x + Self.width > visibleFrame.maxX - 10 { x = visibleFrame.maxX - 10 - Self.width }
        x = max(x, visibleFrame.minX + 10)
        anchor = NSPoint(x: x, y: min(point.y - 16, visibleFrame.maxY - 10))
        let appearing = !isVisible
        relayout()
        if appearing {
            alphaValue = 0
            orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.14
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                animator().alphaValue = 1
            }
        } else {
            orderFrontRegardless()
        }
        if takeFocus { makeKey() }
        installClickMonitor()
    }

    func dismiss() {
        wordPopover?.close()
        guard isVisible else { return }
        orderOut(nil)
        if let m = clickMonitor { NSEvent.removeMonitor(m); clickMonitor = nil }
        onClose?()
    }

    private func relayoutIfVisible() { if isVisible { relayout() } }

    /// Lay out offscreen (used to warm up AppKit before the first real show).
    func warmLayout() { root.layoutSubtreeIfNeeded(); _ = stack.fittingSize }

    /// Show once, invisibly and off-screen: the first on-screen Liquid Glass render costs ~0.4 s.
    func warmGlass() {
        alphaValue = 0
        setFrame(NSRect(x: -10_000, y: -10_000, width: Self.width, height: 200), display: true)
        orderFrontRegardless()
        displayIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.orderOut(nil)
            self?.alphaValue = 1
        }
    }

    private func relayout() {
        root.layoutSubtreeIfNeeded()
        let content = ceil(stack.fittingSize.height)
        let h = min(content + Self.topPad + 8 + Self.barHeight + 12, maxHeight)
        var f = NSRect(x: anchor.x, y: anchor.y - h, width: Self.width, height: h)
        if visibleFrame.height > 0, f.minY < visibleFrame.minY + 10 { f.origin.y = visibleFrame.minY + 10 }
        // whole points: a fractional origin blurs every glyph (very visible on 1× displays)
        f = NSRect(x: f.origin.x.rounded(), y: f.origin.y.rounded(), width: f.width, height: f.height.rounded())
        settingFrame = true
        setFrame(f, display: isVisible)       // not visible yet: it will draw once when ordered in
        settingFrame = false
        invalidateShadow()
    }

    func windowDidMove(_ notification: Notification) {
        guard !settingFrame else { return }
        anchor = NSPoint(x: frame.minX, y: frame.maxY)   // user dragged it: keep their position
    }

    private func installClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            guard let self, !self.pinned else { return }
            self.dismiss()
        }
    }

    // MARK: - Actions

    @objc private func chipClicked(_ sender: NSButton) {
        guard let id = sender.identifier?.rawValue, let m = Module(rawValue: id) else { return }
        onRunModule?(m)
    }

    @objc private func speakClicked() { onSpeak?(sourceText) }

    @objc private func copyClicked() {
        let text: String
        if let t = sections[.translate]?.raw, !t.isEmpty {
            text = (try? AttributedString(markdown: t, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                .map { String($0.characters) } ?? t
        } else {
            text = wordCopyText ?? sourceText
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copyButton.setSymbol("checkmark")
        copyButton.normalTint = .systemGreen
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            self?.copyButton.setSymbol("square.on.square")
            self?.copyButton.normalTint = .secondaryLabelColor
        }
    }

    @objc private func toggleExpand(_ sender: HoverButton) {
        guard let label = sourceLabel else { return }
        let collapsed = label.maxLines != 0
        label.maxLines = collapsed ? 0 : 3
        sender.title = collapsed ? "收起" : "展开原文"
        sender.setSymbol(collapsed ? "chevron.up" : "chevron.down", size: 10)
        sender.contentTintColor = sender.normalTint
        relayoutIfVisible()
    }

    // MARK: - Word lookup popover

    private weak var lookupAnchor: WordTextView?
    private var lookupHistory: [String] = []

    private func displayLookup() {
        guard let word = lookupHistory.last, let pop = wordPopover else { return }
        let content = WordPopoverView(card: onLookupWord?(word), word: word, typo: typo,
                                      canGoBack: lookupHistory.count > 1) { [weak self] w in self?.onSpeak?(w) }
        content.onLookup = { [weak self] next in
            self?.lookupHistory.append(next)
            self?.displayLookup()
        }
        content.onBack = { [weak self] in
            _ = self?.lookupHistory.popLast()
            self?.displayLookup()
        }
        let size = content.fittingSize
        content.setFrameSize(size)
        guard let host = pop.contentViewController?.view else { return }
        host.subviews = [content]
        host.setFrameSize(size)
        pop.contentSize = size
    }

    private func showWordPopover(_ word: String, rect: NSRect, in view: WordTextView) {
        wordPopover?.close()
        lookupAnchor = view
        lookupHistory = [word]
        let vc = NSViewController()
        vc.view = NSView()
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.contentViewController = vc
        pop.delegate = self
        wordPopover = pop
        displayLookup()
        pop.show(relativeTo: rect.insetBy(dx: 0, dy: -2), of: view, preferredEdge: .maxY)   // below the word
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closed = notification.object as? NSPopover, closed === wordPopover else { return }
        lookupAnchor?.mark(nil)
        lookupHistory.removeAll()
        wordPopover = nil
    }

    @objc private func togglePin() {
        pinned.toggle()
        pinButton.setSymbol(pinned ? "pin.fill" : "pin")
        pinButton.normalTint = pinned ? UI.accent : .secondaryLabelColor
    }
}

/// Top-to-bottom coordinates for the scroll view's document.
final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}
