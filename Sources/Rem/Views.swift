import AppKit

/// Liquid Glass (macOS 26+) through the system's NSGlassEffectView, created at runtime because this
/// toolchain's SDK predates it. Falls back to a classic blurred material on older systems.
enum Glass {
    static var isAvailable: Bool { NSClassFromString("NSGlassEffectView") != nil }

    /// A little body behind the text for contrast. Must be a fixed (non-dynamic) color: the glass
    /// resolves tints once, so `updateTint` is called again whenever light/dark changes.
    static func tint(dark: Bool) -> NSColor {
        dark ? NSColor(srgbRed: 0.10, green: 0.10, blue: 0.12, alpha: 0.6) : NSColor(white: 1, alpha: 0.45)
    }

    static func updateTint(_ glass: NSView, dark: Bool) {
        guard glass.className.contains("GlassEffect") else { return }
        glass.setValue(tint(dark: dark), forKey: "tintColor")
    }

    /// A glass surface hosting `content` (content is sized to fill it).
    static func surface(content: NSView, cornerRadius: CGFloat) -> NSView {
        if let cls = NSClassFromString("NSGlassEffectView") as? NSView.Type {
            let glass = cls.init(frame: .zero)
            glass.setValue(cornerRadius, forKey: "cornerRadius")
            glass.setValue(0, forKey: "style")                  // 0 = regular (frosted, best for reading)
            glass.setValue(tint(dark: false), forKey: "tintColor")
            glass.setValue(content, forKey: "contentView")
            return glass
        }
        let fx = NSVisualEffectView()
        fx.material = .popover
        fx.state = .active
        fx.blendingMode = .behindWindow
        fx.wantsLayer = true
        fx.layer?.cornerRadius = cornerRadius
        fx.layer?.cornerCurve = .continuous
        fx.layer?.masksToBounds = true
        content.frame = fx.bounds
        content.autoresizingMask = [.width, .height]
        fx.addSubview(content)
        return fx
    }
}

/// Type scale. On 1× (non-Retina) displays small text gets one weight heavier: text on translucent
/// surfaces is drawn without font smoothing, and thin strokes look washed out at 1×.
struct Typography {
    var lowDensity = false

    func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        var w = weight
        if lowDensity && size < 16 {
            switch weight {
            case .regular: w = .medium
            case .medium: w = .semibold
            default: break
            }
        }
        return .systemFont(ofSize: size, weight: w)
    }
}

/// Borderless icon / text button that brightens on hover.
final class HoverButton: NSButton {
    var normalTint: NSColor = .secondaryLabelColor { didSet { contentTintColor = normalTint } }
    var hoverTint: NSColor = .labelColor
    private var area: NSTrackingArea?

    convenience init(symbol: String, title: String? = nil, tip: String, size: CGFloat = 14,
                     target: AnyObject, action: Selector) {
        let cfg = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
        let img = NSImage(systemSymbolName: symbol, accessibilityDescription: tip)?.withSymbolConfiguration(cfg) ?? NSImage()
        self.init(title: title ?? "", image: img, target: target, action: action)   // "" — not AppKit's default "Button"
        imagePosition = title == nil ? .imageOnly : .imageLeading
        isBordered = false
        toolTip = tip
        contentTintColor = normalTint
        setContentHuggingPriority(.required, for: .horizontal)
    }

    func setSymbol(_ name: String, size: CGFloat = 14) {
        image = NSImage(systemSymbolName: name, accessibilityDescription: toolTip)?
            .withSymbolConfiguration(.init(pointSize: size, weight: .medium))
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let area { removeTrackingArea(area) }
        let a = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(a)
        area = a
    }

    override func mouseEntered(with event: NSEvent) { contentTintColor = hoverTint }
    override func mouseExited(with event: NSEvent) { contentTintColor = normalTint }

    /// Text color follows the tint for titled buttons.
    override var contentTintColor: NSColor? {
        didSet {
            guard !title.isEmpty, let font, let c = contentTintColor else { return }
            attributedTitle = NSAttributedString(string: title, attributes: [.font: font, .foregroundColor: c])
        }
    }
}

/// Root content view that reports light/dark changes (to re-tint the glass).
final class AppearanceView: NSView {
    var onAppearanceChange: ((Bool) -> Void)?
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?(effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }
}

/// Thin rounded bar (example quote marker / divider).
final class BarView: NSView {
    private let color: NSColor
    init(color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.cornerRadius = min(bounds.width, bounds.height) / 2
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.backgroundColor = color.cgColor }
    }
}

enum UI {
    /// Multi-line, selectable text that wraps at `width`.
    static func text(_ s: String = "", font: NSFont, color: NSColor = .labelColor, width: CGFloat) -> NSTextField {
        let l = NSTextField(wrappingLabelWithString: s)
        l.font = font
        l.textColor = color
        l.isSelectable = true
        l.allowsEditingTextAttributes = true          // keep attributes while selecting
        l.preferredMaxLayoutWidth = width
        l.setContentCompressionResistancePriority(.required, for: .vertical)
        return l
    }

    static func label(_ s: String, font: NSFont, color: NSColor) -> NSTextField {
        let l = NSTextField(labelWithString: s)
        l.font = font
        l.textColor = color
        return l
    }

    static func vstack(_ views: [NSView], spacing: CGFloat) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .vertical
        s.alignment = .leading
        s.spacing = spacing
        return s
    }

    static func hstack(_ views: [NSView], spacing: CGFloat, align: NSLayoutConstraint.Attribute = .centerY) -> NSStackView {
        let s = NSStackView(views: views)
        s.orientation = .horizontal
        s.spacing = spacing
        s.alignment = align
        return s
    }

    static func spacer() -> NSView {
        let v = NSView()
        v.setContentHuggingPriority(.init(1), for: .horizontal)
        v.setContentCompressionResistancePriority(.init(1), for: .horizontal)
        return v
    }

    static let accent = NSColor.controlAccentColor
    static let hairline = NSColor(name: nil) {
        $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor(white: 1, alpha: 0.12) : NSColor(white: 0, alpha: 0.09)
    }
}
