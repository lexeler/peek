import AppKit
import QuartzCore

/// One screen's island: the black shape over the notch that melts into the glass panel.
///
/// The open panel is laid out once at its full size inside `clip`. Opening and closing only move the
/// clip's outline (a handful of layer properties) — the window server animates that on its own, at
/// the display's refresh rate, even if Peek itself is busy or was swapped out.
final class IslandView: LayerView {
    enum Phase { case collapsed, peeking, expanded }

    private(set) var phase: Phase = .collapsed
    private(set) var geometry: IslandGeometry
    let panel: PanelView

    var onHover: (Bool) -> Void = { _ in }
    var onClick: () -> Void = {}
    var makeMenu: () -> NSMenu? = { nil }
    var onHeightChange: () -> Void = {}

    private let settings: Settings
    private let vpn: VPNService
    private let indicator = IndicatorView(frame: .zero)
    private let flares: Flares
    private let clip = LayerView(frame: .zero)
    private let glass = NSGlassEffectView()
    private let veil = PassiveView(frame: .zero)
    private let top: TopTreatment
    /// On top of everything, invisible while the panel is open.
    private let black = PassiveView(frame: .zero)
    private var tracker: Tracker?
    private var hoverArea: NSTrackingArea?

    init(geometry: IslandGeometry, environment: AppEnvironment, actions: IslandActions) {
        self.geometry = geometry
        settings = environment.settings
        vpn = environment.vpn
        panel = PanelView(geometry: geometry, environment: environment, actions: actions)
        flares = Flares(size: geometry.expandedFlare)
        top = TopTreatment(geometry: geometry)
        super.init(frame: .zero)

        let tall = CGRect(x: 0, y: 0, width: geometry.expandedBodyWidth, height: geometry.windowSize.height)
        clip.layer?.masksToBounds = true
        if geometry.hasNotch { clip.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] }
        glass.cornerRadius = geometry.expandedBottomRadius
        veil.frame = tall
        top.frame = tall
        black.frame = tall
        black.layer?.backgroundColor = Palette.black
        [glass, veil, top, panel, black].forEach(clip.addSubview)
        [indicator, flares, clip].forEach(addSubview)

        panel.onHeightChange = { [weak self] in self?.panelHeightChanged() }
        setContentHidden(true)
        tracker = Tracker { [weak self] in self?.applyStyle() }
    }

    // MARK: - Appearance

    private var usesEar: Bool { geometry.hasNotch && settings.indicator.usesEar }

    private func applyStyle() {
        glass.style = settings.glass.glass
        veil.layer?.backgroundColor = veilColor
        top.style = settings.topStyle
        flares.openColor = settings.topStyle == .band ? Palette.black : veilColor
        // Rim and glow show only around the island, so they sit under it; dots and strokes are on top.
        let below = !geometry.hasNotch || settings.indicator.drawsBelowIsland
        if (subviews.first === indicator) != below {
            addSubview(indicator, positioned: below ? .below : .above, relativeTo: nil)
        }
        arrange(curve: nil)
        // Read here in every phase, or the tracker would lose sight of them while the panel is open.
        showIndicator(settings.indicator, vpn.state)
    }

    private func showIndicator(_ style: IndicatorStyle, _ state: VPNService.State) {
        guard phase != .expanded else { return } // invisible; brought up to date when the panel closes
        indicator.show(.init(geometry: geometry, style: style, state: state, isPeeking: phase == .peeking),
                       top: CGPoint(x: bounds.width / 2, y: geometry.topInset))
    }

    /// A neutral veil over the glass: the transparency slider controls how much of it there is.
    private var veilColor: CGColor {
        NSColor(gray: isDark ? 0.07 : 0.97, alpha: (1 - settings.transparency) * 0.85).cgColor
    }

    override func paint() {
        veil.layer?.backgroundColor = veilColor
        flares.openColor = settings.topStyle == .band ? Palette.black : veilColor
    }

    // MARK: - Phases

    func show(_ phase: Phase, _ curve: Motion.Curve) {
        guard phase != self.phase else { return }
        let old = self.phase
        self.phase = phase
        if phase == .expanded {
            setContentHidden(false)
            displayIfNeeded()
        }
        let blackness = black.layer?.onScreen.opacity ?? 1
        black.alphaValue = phase == .expanded ? 0 : 1
        black.layer?.spring("opacity", from: blackness, to: Float(black.alphaValue), curve)
        arrange(curve: curve)
        showIndicator(settings.indicator, vpn.state)

        if phase == .expanded {
            indicator.fade(to: 0, duration: 0.12)
            panel.willAppear()
        } else if old == .expanded {
            indicator.fade(to: 1, duration: 0.12)
            panel.willDisappear()
        }
    }

    /// Closed and settled: no glass and no panel in the layer tree, so nothing is composited.
    func settle() { setContentHidden(true) }

    /// Has everything drawn once behind the closed island, so that the first open is like any other.
    func prewarm() {
        guard phase == .collapsed else { return }
        setContentHidden(false)
        displayIfNeeded()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            if let self, self.phase == .collapsed { self.settle() }
        }
    }

    private func setContentHidden(_ hidden: Bool) {
        [glass, veil, top, panel].forEach { $0.isHidden = hidden }
    }

    // MARK: - Outline

    private struct Outline {
        var size: CGSize
        var radius: CGFloat
        var offset: CGFloat = 0
    }

    private var outline: Outline {
        guard phase != .expanded else {
            return Outline(size: CGSize(width: geometry.expandedBodyWidth, height: panel.height), radius: geometry.expandedBottomRadius)
        }
        let peeking = phase == .peeking
        var size = geometry.collapsedSize(ear: usesEar, peeking: peeking)
        size.width -= 2 * geometry.collapsedFlare
        return Outline(size: size, radius: geometry.collapsedShape(peeking: peeking).bottomRadius,
                       offset: geometry.collapsedOffset(ear: usesEar))
    }

    /// x = 0 is the middle of the island, whatever the window's size. So growing the window moves
    /// nothing in here, and an animation can safely start from what is on screen at that moment.
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        Motion.instantly { setBoundsOrigin(CGPoint(x: -newSize.width / 2, y: 0)) }
        arrange(curve: nil)
        showIndicator(settings.indicator, vpn.state)
    }

    private func panelHeightChanged() {
        if phase == .expanded { arrange(curve: Motion.resize) } else { layoutGlass() }
        onHeightChange()
    }

    /// Matches the glass to the open panel. With a notch its top corners stay above the screen edge.
    private func layoutGlass() {
        let above: CGFloat = geometry.hasNotch ? 60 : 0
        glass.frame = CGRect(x: 0, y: -above, width: geometry.expandedBodyWidth, height: panel.height + above)
    }

    /// Moves the island to its current outline; with a curve, from wherever it is on screen now.
    /// Without one it is put there at once, unless it is there or on its way there already.
    private func arrange(curve: Motion.Curve?) {
        guard let layer = clip.layer else { return }
        let target = outline
        let anchor = layer.anchorPoint
        let shown = layer.onScreen
        let old = Outline(size: shown.bounds.size, radius: shown.cornerRadius,
                          offset: shown.position.x + (0.5 - anchor.x) * shown.bounds.width)

        func position(_ outline: Outline) -> CGPoint {
            CGPoint(x: outline.offset + (anchor.x - 0.5) * outline.size.width,
                    y: geometry.topInset + anchor.y * outline.size.height)
        }
        /// The clip is a window onto the full-size panel: centred horizontally, pinned to the top.
        func window(_ size: CGSize) -> CGRect {
            CGRect(x: (geometry.expandedBodyWidth - size.width) / 2, y: 0, width: size.width, height: size.height)
        }

        Motion.instantly {
            layoutGlass()
            indicator.frame = bounds
            flares.frame = bounds
            flares.setBoundsOrigin(bounds.origin)
        }
        updateHoverArea()
        let frame = CGRect(x: target.offset - target.size.width / 2, y: geometry.topInset,
                           width: target.size.width, height: target.size.height)
        guard curve != nil || frame != clip.frame || target.radius != layer.cornerRadius else { return }

        Motion.instantly {
            clip.frame = frame
            clip.setBoundsOrigin(window(target.size).origin)
            layer.cornerRadius = target.radius
        }
        if let curve {
            layer.spring("position", from: position(old), to: layer.position, curve)
            layer.spring("bounds", from: window(old.size), to: layer.bounds, curve)
            layer.spring("cornerRadius", from: old.radius, to: target.radius, curve)
        } else {
            ["position", "bounds", "cornerRadius"].forEach(layer.removeAnimation)
        }
        flares.move(mid: target.offset, halfWidth: target.size.width / 2, open: phase == .expanded,
                    from: (old.offset, old.size.width / 2), scale: geometry.hasNotch ? geometry.collapsedFlare / geometry.expandedFlare : 1, curve)
    }

    // MARK: - Pointer

    /// The island plus everything above it, up to the edge of the screen: a pointer thrown at the top
    /// of the screen stops right there, in the gap above a floating island.
    private var hoverRect: CGRect {
        let size = outline.size
        let flare = phase == .expanded ? geometry.expandedFlare : geometry.collapsedFlare
        return CGRect(x: outline.offset - size.width / 2 - flare, y: 0,
                      width: size.width + 2 * flare, height: geometry.topInset + size.height)
    }

    /// Tracks exactly the island: moving the pointer anywhere else costs nothing.
    private func updateHoverArea() {
        let rect = hoverRect
        if let hoverArea {
            guard hoverArea.rect != rect else { return }
            removeTrackingArea(hoverArea)
        }
        let area = NSTrackingArea(rect: rect, options: [.mouseEnteredAndExited, .activeAlways], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) { onHover(true) }
    override func mouseExited(with event: NSEvent) { onHover(false) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { if phase != .expanded { onClick() } }
    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }
}

/// The concave corners that join an attached island to the top edge of the screen.
private final class Flares: PassiveView {
    private let left = CAShapeLayer()
    private let right = CAShapeLayer()
    var openColor = Palette.black { didSet { recolor() } }
    private var isOpen = false

    init(size: CGFloat) {
        super.init(frame: .zero)
        guard size > 0 else { isHidden = true; return }
        for corner in [left, right] {
            corner.path = IslandShape.flarePath(size: size)
            corner.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            corner.anchorPoint = CGPoint(x: 1, y: 0) // the corner that touches the island's body
            layer?.addSublayer(corner)
        }
    }

    private func recolor() {
        Motion.instantly { [left, right].forEach { $0.fillColor = isOpen ? openColor : Palette.black } }
    }

    func move(mid: CGFloat, halfWidth: CGFloat, open: Bool, from: (mid: CGFloat, halfWidth: CGFloat), scale: CGFloat, _ curve: Motion.Curve?) {
        guard !isHidden else { return }
        isOpen = open
        let size = open ? 1 : scale
        for (corner, side) in [(left, CGFloat(-1)), (right, CGFloat(1))] {
            let shown = corner.presentation() ?? corner
            let (oldTransform, oldColor) = (shown.transform, shown.fillColor)
            Motion.instantly {
                corner.position = CGPoint(x: mid + side * halfWidth, y: 0)
                corner.transform = CATransform3DMakeScale(-side * size, size, 1) // the right one is mirrored
                corner.fillColor = open ? openColor : Palette.black
            }
            if let curve {
                corner.spring("position", from: CGPoint(x: from.mid + side * from.halfWidth, y: 0), to: corner.position, curve)
                corner.spring("transform", from: oldTransform, to: corner.transform, curve)
                corner.spring("fillColor", from: oldColor, to: corner.fillColor, curve)
            } else {
                corner.removeAllAnimations()
            }
        }
    }
}

/// How the open glass meets the camera housing (screens with a notch only).
private final class TopTreatment: PassiveView {
    private let geometry: IslandGeometry
    var style: TopStyle? { didSet { if style != oldValue { rebuild() } } }

    init(geometry: IslandGeometry) {
        self.geometry = geometry
        super.init(frame: .zero)
    }

    private func rebuild() {
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        guard geometry.hasNotch else { return }
        let width = geometry.expandedBodyWidth
        switch style {
        case .melt:
            // A soft shadow hugging the camera housing: no band, the notch just dissolves into glass.
            let size = geometry.collapsedSize(ear: false, peeking: false)
            let core = CAShapeLayer()
            let shape = geometry.collapsedShape(peeking: false)
            core.path = shape.path(in: CGRect(x: (width - size.width) / 2, y: 0, width: size.width, height: size.height))
            core.fillColor = Palette.black
            core.shadowPath = shape.path(in: CGRect(x: (width - size.width) / 2 - 5, y: 0, width: size.width + 10, height: size.height + 6))
            core.shadowColor = Palette.black
            core.shadowOpacity = 1
            core.shadowRadius = 9
            core.shadowOffset = .zero
            layer?.addSublayer(core)
        case .band:
            let band = CALayer()
            band.backgroundColor = Palette.black
            band.frame = CGRect(x: 0, y: 0, width: width, height: geometry.bandHeight)
            let fade = CAGradientLayer()
            fade.colors = [Palette.black, NSColor(gray: 0, alpha: 0).cgColor]
            fade.frame = CGRect(x: 0, y: geometry.bandHeight, width: width, height: 18)
            layer?.addSublayer(band)
            layer?.addSublayer(fade)
        case .glass, nil:
            break
        }
    }
}
