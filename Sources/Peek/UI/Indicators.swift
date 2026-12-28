import AppKit
import QuartzCore

/// The only thing visible while the island is closed: a quiet VPN status hint around it.
/// Every style is a few static layers — no idle animation, no idle cost.
final class IndicatorView: PassiveView {
    struct Look: Equatable {
        var geometry: IslandGeometry
        var style: IndicatorStyle
        var state: VPNService.State
        var isPeeking = false
    }

    private var look: Look?

    /// Lays the indicator out around an island whose top centre is at `top` in this view.
    func show(_ look: Look, top: CGPoint) {
        if look != self.look {
            self.look = look
            layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
            make(look).forEach { layer?.addSublayer($0) }
        }
        // Sublayers are laid out around x = 0, so moving the origin is enough.
        setBoundsOrigin(CGPoint(x: -top.x, y: -top.y))
    }

    // MARK: - Layers

    /// The "rim": the island looks a hair larger, black melting into colour at its edge.
    private static let rim = (width: CGFloat(5), blur: CGFloat(4), on: 0.75, off: 0.5)

    private func make(_ look: Look) -> [CALayer] {
        let geometry = look.geometry
        let on = look.state == .connected
        let color = Self.color(look.state)
        let size = geometry.collapsedSize(ear: look.style.usesEar, peeking: look.isPeeking)
        let shape = geometry.collapsedShape(peeking: look.isPeeking)
        let body = CGRect(x: -size.width / 2, y: 0, width: size.width, height: size.height)
        if look.style == .none { return [] }

        guard geometry.hasNotch else { // virtual island: one look for every style
            let width = Self.rim.width - 1
            let outer = body.insetBy(dx: -width, dy: -width)
            return rim(outer: CGPath(roundedRect: outer, cornerWidth: outer.height / 2, cornerHeight: outer.height / 2, transform: nil),
                       inner: CGPath(roundedRect: body, cornerWidth: body.height / 2, cornerHeight: body.height / 2, transform: nil),
                       blur: Self.rim.blur - 1, state: look.state)
        }

        switch look.style {
        case .rim:
            let width = Self.rim.width
            let outer = CGRect(x: body.minX - width, y: 0, width: body.width + 2 * width, height: body.height + width)
            return rim(outer: shape.path(in: outer), inner: shape.path(in: body), blur: Self.rim.blur, state: look.state)

        case .edge:
            // Light catching the lower edge: strongest along the bottom, fading up the sides.
            let rect = CGRect(x: body.minX - 0.6, y: 0, width: body.width + 1.2, height: body.height + 0.6)
            let light = gradient([color.withAlphaComponent(0), color.withAlphaComponent((on ? 0.95 : 0.6) * color.alphaComponent)],
                                 from: CGPoint(x: 0.5, y: 0), to: CGPoint(x: 0.5, y: 1), frame: rect.insetBy(dx: -2, dy: -2))
            let stroke = CAShapeLayer()
            stroke.path = shape.path(in: CGRect(origin: CGPoint(x: 2, y: 2), size: rect.size))
            stroke.fillColor = nil
            stroke.strokeColor = Palette.black
            stroke.lineWidth = 1.2
            light.mask = stroke
            return [light]

        case .led:
            // A tiny lit LED inside a black "ear" to the right of the notch.
            let center = CGPoint(x: size.width / 2 - geometry.collapsedFlare, y: size.height / 2)
            let dot = CAShapeLayer()
            dot.path = CGPath(ellipseIn: CGRect(x: center.x - 2.5, y: center.y - 2.5, width: 5, height: 5), transform: nil)
            dot.fillColor = color.cgColor
            if look.state.isBusy { dot.lineWidth = 1.3; dot.strokeColor = color.cgColor; dot.fillColor = Palette.black }
            var layers: [CALayer] = [dot]
            if on {
                dot.shadowColor = color.cgColor
                dot.shadowOpacity = 0.9
                dot.shadowRadius = 3
                dot.shadowOffset = .zero
                let glint = CAShapeLayer()
                glint.path = CGPath(ellipseIn: CGRect(x: center.x - 1.5, y: center.y - 1.7, width: 2, height: 2), transform: nil)
                glint.fillColor = NSColor(gray: 1, alpha: 0.7).cgColor
                layers.append(glint)
            }
            return layers

        case .line:
            let width = geometry.notch.width * 0.62
            let line = gradient([color.withAlphaComponent(0), color, color.withAlphaComponent(0)],
                                from: CGPoint(x: 0, y: 0.5), to: CGPoint(x: 1, y: 0.5),
                                frame: CGRect(x: -width / 2, y: size.height + 3.5, width: width, height: 1.5))
            line.cornerRadius = 0.75
            if on {
                line.shadowColor = color.cgColor
                line.shadowOpacity = 0.7
                line.shadowRadius = 2.5
                line.shadowOffset = .zero
            }
            return [line]

        case .glow:
            // A faint light spilling from under the notch — kept tight so it never washes over windows.
            let width = geometry.notch.width + 16
            let glow = gradient([color.withAlphaComponent(on ? 0.42 : 0.22), color.withAlphaComponent(0)],
                                from: CGPoint(x: 0.5, y: 0.5), to: CGPoint(x: 1, y: 1),
                                frame: CGRect(x: -width / 2, y: size.height - 10, width: width, height: 20))
            glow.type = .radial
            return [glow]

        case .none:
            return []
        }
    }

    /// A coloured outline with black bleeding outwards over it. The black island covers the centre.
    private func rim(outer: CGPath, inner: CGPath, blur: CGFloat, state: VPNService.State) -> [CALayer] {
        let band = CAShapeLayer()
        band.path = outer
        band.fillColor = Self.rimColor(state).cgColor
        let bleed = CALayer()
        bleed.shadowPath = inner
        bleed.shadowColor = Palette.black
        bleed.shadowOpacity = 1
        bleed.shadowRadius = blur
        bleed.shadowOffset = .zero
        let mask = CAShapeLayer()
        mask.path = outer
        bleed.mask = mask
        return [band, bleed]
    }

    private func gradient(_ colors: [NSColor], from: CGPoint, to: CGPoint, frame: CGRect) -> CAGradientLayer {
        let layer = CAGradientLayer()
        layer.colors = colors.map(\.cgColor)
        layer.startPoint = from
        layer.endPoint = to
        layer.frame = frame
        return layer
    }

    private static func color(_ state: VPNService.State) -> NSColor {
        switch state {
        case .connected: Palette.green
        case .connecting, .disconnecting: Palette.green.withAlphaComponent(0.55)
        case .disconnected, .unavailable: Palette.gray.withAlphaComponent(0.75)
        }
    }

    /// Opaque, so the rim reads as "the notch got a little bigger" on any wallpaper —
    /// a translucent tint turns muddy over bright menu bars.
    private static func rimColor(_ state: VPNService.State) -> NSColor {
        let (base, strength) = switch state {
        case .connected: (Palette.green, rim.on)
        case .connecting, .disconnecting: (Palette.green, rim.on * 0.6)
        case .disconnected, .unavailable: (Palette.gray, rim.off)
        }
        return base.mixed(1 - strength, gray: 0)
    }
}
