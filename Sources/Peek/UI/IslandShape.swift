import CoreGraphics

/// The island outline.
///
/// Attached mode (`flare > 0`, notch screens): the top edge is flush with the screen and flares
/// outward with concave curves like the hardware notch; the bottom corners are rounded.
/// Floating mode (`flare == 0`, virtual island): a rounded rectangle / capsule.
struct IslandShape {
    var flare: CGFloat
    var topRadius: CGFloat
    var bottomRadius: CGFloat

    /// Top-left origin (flipped) coordinates.
    func path(in rect: CGRect) -> CGPath {
        let f = max(0, min(flare, rect.width / 4, rect.height / 2))
        let left = rect.minX + f
        let right = rect.maxX - f
        let bodyWidth = right - left
        let tr = f > 0 ? 0 : max(0, min(topRadius, bodyWidth / 2, rect.height / 2))
        let br = max(0, min(bottomRadius, bodyWidth / 2, rect.height - max(f, tr)))
        let top = rect.minY
        let bottom = rect.maxY

        let path = CGMutablePath()
        if f > 0 {
            path.move(to: CGPoint(x: rect.minX, y: top))
            path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: left, y: top + f), radius: f)
        } else {
            path.move(to: CGPoint(x: left, y: top + tr))
        }
        path.addLine(to: CGPoint(x: left, y: bottom - br))
        path.addArc(tangent1End: CGPoint(x: left, y: bottom), tangent2End: CGPoint(x: left + br, y: bottom), radius: br)
        path.addLine(to: CGPoint(x: right - br, y: bottom))
        path.addArc(tangent1End: CGPoint(x: right, y: bottom), tangent2End: CGPoint(x: right, y: bottom - br), radius: br)
        if f > 0 {
            path.addLine(to: CGPoint(x: right, y: top + f))
            path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: rect.maxX, y: top), radius: f)
        } else {
            path.addLine(to: CGPoint(x: right, y: top + tr))
            path.addArc(tangent1End: CGPoint(x: right, y: top), tangent2End: CGPoint(x: right - tr, y: top), radius: tr)
            path.addLine(to: CGPoint(x: left + tr, y: top))
            path.addArc(tangent1End: CGPoint(x: left, y: top), tangent2End: CGPoint(x: left, y: top + tr), radius: tr)
        }
        path.closeSubpath()
        return path
    }

    /// The concave corner to the left of an attached island's body, `flare` points square.
    static func flarePath(size f: CGFloat) -> CGPath {
        let path = CGMutablePath()
        path.move(to: .zero)
        path.addLine(to: CGPoint(x: f, y: 0))
        path.addLine(to: CGPoint(x: f, y: f))
        path.addArc(tangent1End: CGPoint(x: f, y: 0), tangent2End: .zero, radius: f)
        path.closeSubpath()
        return path
    }
}
