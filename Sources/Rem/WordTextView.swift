import AppKit
import RemCore

/// Read-only text in which a single click on an English word asks for its dictionary entry.
/// Hovering underlines the word; dragging or double-clicking still selects text for copying.
final class WordTextView: NSTextView {
    /// Called with the clicked word and its rectangle (in this view's coordinates).
    var onWordClick: ((String, NSRect) -> Void)?

    /// 0 = unlimited; otherwise the last visible line is truncated with "…".
    var maxLines = 0 {
        didSet {
            textContainer?.maximumNumberOfLines = maxLines
            textContainer?.lineBreakMode = maxLines > 0 ? .byTruncatingTail : .byWordWrapping
            invalidateIntrinsicContentSize()
        }
    }

    private static let posKey = NSAttributedString.Key("RemPartOfSpeech")

    static func definitions(_ lines: [String], width: CGFloat, font: NSFont) -> WordTextView {
        let view = WordTextView(width: width)
        let text = NSMutableAttributedString()
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 2
        style.paragraphSpacing = 4
        for line in lines {
            // Some ECDICT forms omit the period after the WordNet tag.
            let normalized = line.replacingOccurrences(of: #"^([nvasr]) "#, with: "$1. ", options: .regularExpression)
            let parsed = PartOfSpeech.split(normalized)
            if text.length > 0 { text.append(NSAttributedString(string: "\n")) }
            if let pos = parsed.pos {
                let label = ["s.": "adj.", "r.": "adv."][pos] ?? pos
                text.append(NSAttributedString(string: label + "  ", attributes: [
                    .font: NSFont.systemFont(ofSize: font.pointSize - 1, weight: .semibold),
                    .foregroundColor: UI.accent, posKey: true
                ]))
            }
            text.append(NSAttributedString(string: parsed.text, attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
        }
        text.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: text.length))
        view.setText(text)
        return view
    }

    private var hoverRange: NSRange?
    private var markedRange: NSRange?
    private var trackingArea: NSTrackingArea?

    convenience init(width: CGFloat) {
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        storage.addLayoutManager(layout)
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        self.init(frame: NSRect(x: 0, y: 0, width: width, height: 20), textContainer: container)
        isEditable = false
        isSelectable = true
        drawsBackground = false
        textContainerInset = .zero
        isVerticallyResizable = false
        isHorizontallyResizable = false
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: width).isActive = true
        setContentCompressionResistancePriority(.required, for: .vertical)
        setContentHuggingPriority(.required, for: .vertical)
    }

    func setText(_ s: NSAttributedString) {
        textStorage?.setAttributedString(s)
        hoverRange = nil
        markedRange = nil
        invalidateIntrinsicContentSize()
    }

    override var intrinsicContentSize: NSSize {
        guard let lm = layoutManager, let tc = textContainer else { return .zero }
        lm.ensureLayout(for: tc)
        return NSSize(width: NSView.noIntrinsicMetric, height: ceil(lm.usedRect(for: tc).height))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: - Click → look up

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        super.mouseDown(with: event)                    // runs the selection loop until mouse-up
        guard event.clickCount == 1, selectedRange().length == 0, let (word, range) = word(at: p) else { return }
        mark(range)
        onWordClick?(word, rect(for: range))
    }

    /// Highlight the looked-up word (nil clears it).
    func mark(_ range: NSRange?) {
        guard let lm = layoutManager else { return }
        if let old = markedRange { lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: old) }
        markedRange = range
        if let range { lm.addTemporaryAttribute(.backgroundColor, value: UI.accent.withAlphaComponent(0.2), forCharacterRange: range) }
    }

    // MARK: - Hover → dotted underline + hand cursor

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let a = NSTrackingArea(rect: bounds, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                               owner: self)
        addTrackingArea(a)
        trackingArea = a
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        let r = word(at: convert(event.locationInWindow, from: nil))?.1
        if r != hoverRange { setHover(r) }
        if r != nil { NSCursor.pointingHand.set() }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHover(nil)
    }

    func setHover(_ r: NSRange?) {
        guard let lm = layoutManager else { return }
        if let old = hoverRange {
            lm.removeTemporaryAttribute(.underlineStyle, forCharacterRange: old)
            lm.removeTemporaryAttribute(.underlineColor, forCharacterRange: old)
        }
        hoverRange = r
        if let r {
            lm.addTemporaryAttributes([.underlineStyle: NSUnderlineStyle.single.rawValue | NSUnderlineStyle.patternDot.rawValue,
                                       .underlineColor: UI.accent], forCharacterRange: r)
        }
    }

    // MARK: - Geometry

    /// The English word under `p`, if the point is actually on text.
    func word(at p: NSPoint) -> (String, NSRange)? {
        guard let lm = layoutManager, let tc = textContainer, let storage = textStorage, storage.length > 0 else { return nil }
        let pt = NSPoint(x: p.x - textContainerOrigin.x, y: p.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let glyph = lm.glyphIndex(for: pt, in: tc, fractionOfDistanceThroughGlyph: &fraction)
        guard lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc).insetBy(dx: -1, dy: -2).contains(pt) else {
            return nil                                   // empty space after a line
        }
        let ci = lm.characterIndexForGlyph(at: glyph)
        guard ci < storage.length, storage.attribute(Self.posKey, at: ci, effectiveRange: nil) == nil else { return nil }
        let r = selectionRange(forProposedRange: NSRange(location: ci, length: 0), granularity: .selectByWord)
        guard r.length > 0, r.length < 60 else { return nil }
        let raw = (storage.string as NSString).substring(with: r)
        let w = raw.trimmingCharacters(in: CharacterSet(charactersIn: "-'’").union(.letters).inverted)
        guard !w.isEmpty, w.allSatisfy({ $0.isASCII && ($0.isLetter || "-'".contains($0)) }), w.first!.isLetter else { return nil }
        return (w, r)
    }

    func rect(for range: NSRange) -> NSRect {
        guard let lm = layoutManager, let tc = textContainer else { return .zero }
        let g = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        return lm.boundingRect(forGlyphRange: g, in: tc).offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }
}

/// Compact dictionary card shown in a popover when a word in the original text is clicked.
final class WordPopoverView: NSView {
    var onLookup: ((String) -> Void)?
    var onBack: (() -> Void)?
    private let speakAction: () -> Void

    init(card: WordCard?, word: String, typo: Typography, canGoBack: Bool = false, onSpeak: @escaping (String) -> Void) {
        let spoken = card?.headword ?? word
        speakAction = { onSpeak(spoken) }
        super.init(frame: .zero)
        let width: CGFloat = 300
        var rows: [NSView] = []

        let head = UI.label(card?.headword ?? word, font: .systemFont(ofSize: 19, weight: .semibold), color: .labelColor)
        head.isSelectable = true
        var line: [NSView] = [head]
        if let p = card?.phonetic, !p.isEmpty {
            line.append(UI.label("/\(p)/", font: typo.font(13), color: .secondaryLabelColor))
        }
        if canGoBack {
            line.insert(HoverButton(symbol: "chevron.left", tip: "返回上一个词", size: 12, target: self, action: #selector(back)), at: 0)
        }
        line.append(HoverButton(symbol: "speaker.wave.2", tip: "发音", size: 12, target: self, action: #selector(speak)))
        rows.append(UI.hstack(line, spacing: 8, align: .firstBaseline))

        if let card {
            if let note = card.note { rows.append(UI.label(note, font: typo.font(12), color: .tertiaryLabelColor)) }
            let parsed = card.senses.prefix(5).map(PartOfSpeech.split)
            let posFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
            let posWidth = ceil(parsed.compactMap(\.pos).map { ($0 as NSString).size(withAttributes: [.font: posFont]).width }.max() ?? 0) + 8
            for p in parsed {
                let meaning = UI.text(p.text, font: typo.font(14), width: width - (p.pos == nil ? 0 : posWidth))
                if let pos = p.pos {
                    let tag = UI.label(pos, font: p.isDomain ? typo.font(11.5, .medium) : posFont,
                                       color: p.isDomain ? .tertiaryLabelColor : UI.accent)
                    tag.widthAnchor.constraint(equalToConstant: posWidth).isActive = true
                    rows.append(UI.hstack([tag, meaning], spacing: 0, align: .firstBaseline))
                } else {
                    rows.append(meaning)
                }
            }
            if !card.definitions.isEmpty {
                let english = WordTextView.definitions(Array(card.definitions.prefix(2)), width: width, font: typo.font(13))
                english.onWordClick = { [weak self] word, _ in self?.onLookup?(word) }
                rows.append(english)
            }
        } else {
            rows.append(UI.label("词典未收录", font: typo.font(13), color: .secondaryLabelColor))
        }

        let stack = UI.vstack(rows, spacing: 6)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            stack.widthAnchor.constraint(equalToConstant: width),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func back() { onBack?() }
    @objc private func speak() { speakAction() }
}
