import CoreGraphics

/// What stands in for a song's cover when there is none: a quiet grey tile with two joined notes,
/// the same one everywhere a cover shows. Opaque and square; whoever shows it rounds its corners.
enum MissingCover {
    /// `side` in pixels. `dark` is the one for dark surroundings: everything drawn on a screen, and the app in Dark Mode.
    static func image(side: Int, dark: Bool = true) -> CGImage? {
        guard side > 0 else { return nil }
        if let hit = made.first(where: { $0.side == side && $0.dark == dark }) { return hit.image }
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw(c, side: CGFloat(side), dark: dark)
        guard let image = c.makeImage() else { return nil }
        made.append((side, dark, image))
        if made.count > 4 { made.removeFirst() }
        return image
    }

    /// Let go of the pictures (a screensaver's host outlives every run).
    static func purge() { made.removeAll() }

    /// Into `c`, filling a square of `side` from its origin.
    static func draw(_ c: CGContext, side s: CGFloat, dark: Bool = true) {
        let tile = dark ? [grey(0.400, 0.412), grey(0.255, 0.267)] : [grey(0.925, 0.935), grey(0.835, 0.850)]
        let ink = dark ? [grey(0.790, 0.810), grey(0.640, 0.660)] : [grey(0.600, 0.620), grey(0.500, 0.520)]
        fall(c, tile, from: s, to: 0)
        c.saveGState()
        c.concatenate(CGAffineTransform(translationX: 0.274 * s, y: 0.254 * s).scaledBy(x: 0.48 * s, y: 0.48 * s))
        c.addPath(notes)
        c.clip()
        fall(c, ink, from: 1, to: 0)
        c.restoreGState()
    }

    /// Two notes under one beam, 1 high and 0.8 wide, from the lower left.
    static let notes: CGPath = {
        let p = CGMutablePath()
        // The beam and both stems are one line round, its corners just softened.
        let left: CGFloat = 0.238, right: CGFloat = 0.800, stem: CGFloat = 0.066, r: CGFloat = 0.022
        let round = [CGPoint(x: left, y: 0.150), CGPoint(x: left, y: 0.868), CGPoint(x: right, y: 1.000), CGPoint(x: right, y: 0.260),
                     CGPoint(x: right - stem, y: 0.260), CGPoint(x: right - stem, y: 0.745), CGPoint(x: left + stem, y: 0.642), CGPoint(x: left + stem, y: 0.150)]
        p.move(to: CGPoint(x: left, y: 0.5))
        for i in 1...round.count { p.addArc(tangent1End: round[i % round.count], tangent2End: round[(i + 1) % round.count], radius: r) }
        p.closeSubpath()
        // The heads lean, and end flush with their stems.
        var all: CGPath = p
        for (x, y) in [(left + stem, 0.142 as CGFloat), (right, 0.252)] {
            let turn = CGAffineTransform(translationX: x - 0.1553, y: y).rotated(by: 0.36)
            let head = CGMutablePath()
            head.addEllipse(in: CGRect(x: -0.158, y: -0.134, width: 0.316, height: 0.268), transform: turn)
            all = all.union(head)
        }
        return all
    }()

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private static var made: [(side: Int, dark: Bool, image: CGImage)] = []

    /// A grey a breath towards blue, as the system's are.
    private static func grey(_ v: CGFloat, _ b: CGFloat) -> CGColor { CGColor(srgbRed: v, green: v, blue: b, alpha: 1) }

    private static func fall(_ c: CGContext, _ colours: [CGColor], from top: CGFloat, to bottom: CGFloat) {
        guard let g = CGGradient(colorsSpace: space, colors: colours as CFArray, locations: [0, 1]) else { return }
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: top), end: CGPoint(x: 0, y: bottom), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
}
