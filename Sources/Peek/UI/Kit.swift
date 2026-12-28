import AppKit
import QuartzCore

// Small AppKit building blocks of the panel. Everything is plain layer-backed views with manual
// frames: the tree is built once, and every animation is handed to the window server as a whole,
// so nothing is computed per frame inside Peek.

enum Palette {
    /// A calm, slightly minty green — reads as "on" without looking like a neon LED.
    static let green = NSColor(srgbRed: 0.24, green: 0.84, blue: 0.47, alpha: 1)
    static let gray = NSColor(gray: 0.6, alpha: 1)
    static let black = NSColor(gray: 0, alpha: 1).cgColor
}

extension NSColor {
    /// Every layer colour is sRGB. `NSColor(white:)`, `.black` and `.white` live in a gray colour space,
    /// and each conversion between spaces makes ColorSync keep a megabyte of tables (15 MB in total).
    convenience init(gray: CGFloat, alpha: CGFloat) {
        self.init(srgbRed: gray, green: gray, blue: gray, alpha: alpha)
    }

    /// Mixes with black or white, staying in sRGB.
    func mixed(_ fraction: CGFloat, gray: CGFloat) -> NSColor {
        let part = { (component: CGFloat) in component * (1 - fraction) + gray * fraction }
        return NSColor(srgbRed: part(redComponent), green: part(greenComponent), blue: part(blueComponent), alpha: alphaComponent)
    }
}

enum Motion {
    struct Curve {
        var duration: Double
        var bounce: Double = 0
    }

    static var reduce: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var open: Curve { reduce ? Curve(duration: 0.2) : Curve(duration: 0.32, bounce: 0.08) }
    static var close: Curve { reduce ? Curve(duration: 0.15) : Curve(duration: 0.22) }
    static var peek: Curve { reduce ? Curve(duration: 0.15) : Curve(duration: 0.26, bounce: 0.2) }
    static var resize: Curve { reduce ? Curve(duration: 0.2) : Curve(duration: 0.34) }
    static let press = Curve(duration: 0.22, bounce: 0.3)

    /// Changes layers without Core Animation's implicit animations.
    static func instantly(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}

extension CALayer {
    /// What is on screen right now — the starting point when an animation is interrupted.
    var onScreen: CALayer { presentation() ?? self }

    /// The caller sets the final value itself; this only describes how to get there.
    func spring(_ keyPath: String, from: Any?, to: Any?, _ curve: Motion.Curve) {
        let animation = CASpringAnimation(perceptualDuration: curve.duration, bounce: curve.bounce)
        animation.keyPath = keyPath
        animation.fromValue = from
        animation.toValue = to
        add(animation, forKey: keyPath)
    }

    func ease(_ keyPath: String, from: Any?, to: Any?, duration: Double, delay: Double = 0, staysAtEnd: Bool = false) {
        let animation = CABasicAnimation(keyPath: keyPath)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if delay > 0 {
            animation.beginTime = convertTime(CACurrentMediaTime(), from: nil) + delay
            animation.fillMode = .backwards
        }
        if staysAtEnd {
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
        }
        add(animation, forKey: keyPath)
    }

    /// Cross-fades whatever changes in this layer during the current transaction.
    func crossfade(_ duration: Double = 0.2) {
        let transition = CATransition()
        transition.type = .fade
        transition.duration = duration
        add(transition, forKey: "crossfade")
    }
}

extension NSView {
    /// Fades to `alpha` from whatever is visible now.
    func fade(to alpha: CGFloat, duration: Double) {
        let from = layer?.onScreen.opacity
        alphaValue = alpha
        layer?.ease("opacity", from: from, to: Float(alpha), duration: duration)
    }

    /// Fade + a short slide from above.
    func slideIn(delay: Double) {
        guard let layer else { return }
        layer.ease("opacity", from: 0, to: Float(alphaValue), duration: 0.22, delay: delay)
        if !Motion.reduce { layer.ease("transform.translation.y", from: -6, to: 0, duration: 0.22, delay: delay) }
    }
}

/// Runs `apply` now and again after every change of an `@Observable` property it reads.
final class Tracker {
    private let apply: () -> Void

    init(_ apply: @escaping () -> Void) {
        self.apply = apply
        run()
    }

    private func run() {
        withObservationTracking(apply) { [weak self] in
            DispatchQueue.main.async { self?.run() } // after the change; several at once collapse into one
        }
    }
}

/// Flipped, layer-backed view that paints itself with layer properties (no drawing, no bitmaps).
class LayerView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    /// Called when needed: first display, `needsDisplay`, light/dark switch.
    override func updateLayer() { Motion.instantly(paint) }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    /// Set colours here; dynamic system colours resolve for the current appearance.
    func paint() {}

    var isDark: Bool { effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }
    /// The text colour at a fraction of its strength.
    func ink(_ alpha: CGFloat) -> CGColor { NSColor(gray: isDark ? 1 : 0, alpha: alpha * 0.85).cgColor }
}

/// Decoration: clicks go to whatever is beneath it, even when it is on top or fully transparent.
class PassiveView: LayerView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Inner card on the glass: hierarchy without stacking glass on glass.
class CardView: LayerView {
    /// The barely-there variant (the resting translator line).
    var isQuiet = false { didSet { if isQuiet != oldValue { needsDisplay = true } } }

    init(radius: CGFloat) {
        super.init(frame: .zero)
        layer?.cornerRadius = radius
        layer?.cornerCurve = .continuous
        layer?.borderWidth = 0.5
    }

    override func paint() {
        let fill = isDark ? NSColor(gray: 1, alpha: isQuiet ? 0.04 : 0.07) : NSColor(gray: 1, alpha: isQuiet ? 0.18 : 0.32)
        let edge = isDark ? NSColor(gray: 1, alpha: isQuiet ? 0.06 : 0.09) : NSColor(gray: 0, alpha: isQuiet ? 0.05 : 0.07)
        layer?.backgroundColor = fill.cgColor
        layer?.borderColor = edge.cgColor
    }
}

final class TextLabel: NSTextField {
    init(_ text: String = "", size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .labelColor, lines: Int = 1) {
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        font = .systemFont(ofSize: size, weight: weight)
        textColor = color
        maximumNumberOfLines = lines
        lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
        cell?.truncatesLastVisibleLine = true
        cell?.usesSingleLineMode = lines == 1
        stringValue = text
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Changes the text (with a cross-fade); does nothing if it is the same.
    func set(_ text: String, fading: Bool) {
        guard text != stringValue else { return }
        if fading { layer?.crossfade() }
        stringValue = text
    }

    func height(forWidth width: CGFloat) -> CGFloat {
        (cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: 10_000)).height ?? 0).rounded(.up)
    }

    var lineHeight: CGFloat { height(forWidth: 10_000) }
    var textWidth: CGFloat { (cell?.cellSize.width ?? 0).rounded(.up) }
}

final class SymbolView: NSImageView {
    private var name = ""
    private let configuration: NSImage.SymbolConfiguration

    init(_ name: String, size: CGFloat, weight: NSFont.Weight = .semibold, tint: NSColor = .labelColor) {
        configuration = NSImage.SymbolConfiguration(pointSize: size, weight: weight)
        super.init(frame: .zero)
        wantsLayer = true
        imageScaling = .scaleNone
        contentTintColor = tint
        set(name, fading: false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func set(_ name: String, fading: Bool) {
        guard name != self.name else { return }
        self.name = name
        if fading { layer?.crossfade(0.15) }
        image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(configuration)
    }
}

/// Clickable area with hover and springy press feedback. Subclass or fill with subviews.
class PressButton: LayerView {
    var action: () -> Void = {}
    var pressedScale: CGFloat = 0.92
    var isEnabled = true
    private(set) var isHovering = false { didSet { if isHovering != oldValue { hoverChanged() } } }
    private var isPressed = false { didSet { if isPressed != oldValue { pressChanged() } } }

    init(label: String) {
        super.init(frame: .zero)
        toolTip = label
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(label)
    }

    func hoverChanged() {}

    private func pressChanged() {
        guard let layer else { return }
        let scale = isPressed ? pressedScale : 1
        // The layer's anchor is its origin, so scaling about the centre needs a shift.
        var transform = CATransform3DMakeTranslation(bounds.midX * (1 - scale), bounds.midY * (1 - scale), 0)
        transform = CATransform3DScale(transform, scale, scale, 1)
        let from = layer.onScreen.transform
        Motion.instantly { layer.transform = transform }
        layer.spring("transform", from: from, to: transform, Motion.press)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingAreas.isEmpty else { return }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func mouseEntered(with event: NSEvent) { isHovering = true }
    override func mouseExited(with event: NSEvent) { isHovering = false }
    override func viewDidHide() {
        super.viewDidHide()
        isHovering = false
        isPressed = false
    }

    private func contains(_ event: NSEvent) -> Bool { bounds.contains(convert(event.locationInWindow, from: nil)) }
    override func mouseDown(with event: NSEvent) { isPressed = isEnabled }
    override func mouseDragged(with event: NSEvent) { if isEnabled { isPressed = contains(event) } }
    override func mouseUp(with event: NSEvent) {
        let fire = isPressed && contains(event)
        isPressed = false
        if fire { action() }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        action()
        return true
    }
}

/// Icon button used for media controls and the gear.
final class IconButton: PressButton {
    let symbol: SymbolView
    private let dim: CGFloat
    private let bright: CGFloat

    init(_ name: String, label: String, size: CGFloat, tint: NSColor = .labelColor, dim: CGFloat = 0.88, bright: CGFloat = 1) {
        symbol = SymbolView(name, size: size, tint: tint)
        self.dim = dim
        self.bright = bright
        super.init(label: label)
        pressedScale = 0.82
        symbol.alphaValue = dim
        addSubview(symbol)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        symbol.frame = bounds
    }

    override func hoverChanged() { symbol.fade(to: isHovering ? bright : dim, duration: 0.15) }
}

/// A rounded text button.
final class CapsuleButton: PressButton {
    let title: TextLabel
    private let icon: SymbolView?
    private let size: CGFloat
    private let padding: CGSize
    private let gap: CGFloat
    var fill: CGFloat = 0.1

    init(_ text: String, icon: String? = nil, size: CGFloat, color: NSColor = .labelColor, padding: CGSize, label: String) {
        title = TextLabel(text, size: size, weight: .semibold, color: color)
        self.icon = icon.map { SymbolView($0, size: size * 0.9) }
        self.size = size
        self.padding = padding
        gap = size * 0.5
        super.init(label: label)
        addSubview(title)
        if let icon = self.icon { addSubview(icon) }
    }

    private var iconWidth: CGFloat { icon.map { ($0.image?.size.width ?? 0) + gap } ?? 0 }
    /// Makes the text a little smaller (never below 80 %) if the button would be wider than `width`.
    func shrink(toFit width: CGFloat) {
        for step in 0...4 where step == 0 || fittingWidth > width {
            title.font = .systemFont(ofSize: size * (1 - 0.05 * CGFloat(step)), weight: .semibold)
        }
    }

    var fittingWidth: CGFloat { title.textWidth + iconWidth + 2 * padding.width }
    var fittingHeight: CGFloat { title.lineHeight + 2 * padding.height }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layer?.cornerRadius = newSize.height / 2
        let height = title.lineHeight
        let y = ((newSize.height - height) / 2).rounded()
        icon?.frame = CGRect(x: padding.width, y: y, width: iconWidth - gap, height: height)
        title.frame = CGRect(x: padding.width + iconWidth, y: y,
                             width: max(newSize.width - 2 * padding.width - iconWidth, 0), height: height)
    }

    override func paint() { layer?.backgroundColor = ink(fill) }
}

/// Indeterminate progress ring; the rotation runs in the window server and only while visible.
final class Spinner: PassiveView {
    private let arc = CAShapeLayer()

    init(size: CGFloat) {
        super.init(frame: CGRect(x: 0, y: 0, width: size, height: size))
        arc.frame = bounds
        arc.path = CGPath(ellipseIn: bounds.insetBy(dx: 1.5, dy: 1.5), transform: nil)
        arc.fillColor = nil
        arc.lineWidth = max(1.5, size * 0.11)
        arc.lineCap = .round
        arc.strokeEnd = 0.7
        layer?.addSublayer(arc)
        isHidden = true
    }

    override func paint() { arc.strokeColor = ink(0.7) }

    override var isHidden: Bool {
        didSet {
            if isHidden {
                arc.removeAllAnimations()
            } else if arc.animation(forKey: "spin") == nil {
                let spin = CABasicAnimation(keyPath: "transform.rotation.z")
                spin.toValue = 2 * Double.pi
                spin.duration = 0.8
                spin.repeatCount = .infinity
                arc.add(spin, forKey: "spin")
            }
        }
    }
}
