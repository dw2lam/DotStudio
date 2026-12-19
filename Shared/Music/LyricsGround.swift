//  LyricsGround.swift — what's drawn right behind the lyrics: black, or the song's cover filling
//  the screen, darkened just enough to read over. MusicOverlayLayer puts it under the words of the
//  Lyrics layout; the app's own windows (App/LyricsWindows.swift) under theirs. A still picture:
//  nothing in it is redrawn as the words move. Main thread only.

import AppKit
import QuartzCore

final class LyricsGround: CALayer {
    enum Kind: Equatable { case none, black, cover }

    private(set) var kind = Kind.none
    private let picture = CALayer(), dim = CALayer()
    private var art: CGImage?
    /// This display's part of a cover that spans several (nil: the whole cover is here).
    var span: LyricsCanvas? { didSet { if span != oldValue { setNeedsLayout() } } }
    static let fadeSeconds = 0.6

    override init() {
        super.init()
        masksToBounds = true
        backgroundColor = CGColor(gray: 0, alpha: 1)
        opacity = 0
        picture.contentsGravity = .resizeAspectFill
        picture.masksToBounds = true
        picture.minificationFilter = .trilinear
        dim.backgroundColor = CGColor(gray: 0, alpha: 1)
        dim.opacity = 0
        addSublayer(picture)
        addSublayer(dim)
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { super.init(coder: coder) }
    override func action(forKey event: String) -> CAAction? { NSNull() }

    override func layoutSublayers() {
        super.layoutSublayers()
        if let s = span {
            let kx = bounds.width / max(s.part.width, 1), ky = bounds.height / max(s.part.height, 1)
            picture.frame = CGRect(x: -s.part.minX * kx, y: -s.part.minY * ky, width: s.size.width * kx, height: s.size.height * ky)
        } else { picture.frame = bounds }
        dim.frame = bounds
        mask?.frame = bounds
    }

    /// Over the lock screen: solid behind the words and fading a long way up and down, so the
    /// clock and the password under the window show through (at four fifths at least). Shares of
    /// the height, from the bottom.
    static let vignette: [(at: Double, strength: Double)] = [
        (0, 0.08), (0.14, 0.14), (0.23, 0.30), (0.31, 0.76), (0.38, 1), (0.60, 1), (0.67, 0.76), (0.745, 0.30), (0.83, 0.14), (1, 0.08)]
    func letThrough() {
        let m = CAGradientLayer()
        m.startPoint = CGPoint(x: 0.5, y: 0); m.endPoint = CGPoint(x: 0.5, y: 1)
        m.colors = Self.vignette.map { CGColor(gray: 0, alpha: $0.strength) }
        m.locations = Self.vignette.map { NSNumber(value: $0.at) }
        m.frame = bounds
        mask = m
    }

    func set(_ k: Kind, art new: CGImage?, animated: Bool) {
        defer { layoutIfNeeded() }          // the picture is in place for the very first frame
        let image = k == .cover ? new : nil
        if image !== art {
            // (leaving, the picture stays until the fade is over)
            if k == .cover {
                if animated, kind == .cover {
                    let a = CABasicAnimation(keyPath: "contents")
                    a.fromValue = picture.contents
                    a.duration = Self.fadeSeconds
                    picture.add(a, forKey: "contents")
                }
                picture.contents = image
                dim.opacity = Float(image.map(Self.darkening) ?? 0)
                art = image
            } else if k == .black {
                picture.contents = nil; dim.opacity = 0; art = nil
            }
        }
        guard k != kind else { return }
        kind = k
        let to: Float = k == .none ? 0 : 1
        if animated, opacity != to {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = presentation()?.opacity ?? opacity
            a.duration = Self.fadeSeconds
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            add(a, forKey: "fade")
        }
        opacity = to
    }

    /// How much black goes over a cover: more over a bright one, so white words always read.
    static func darkening(_ i: CGImage) -> Double {
        var px = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        c?.interpolationQuality = .medium
        c?.draw(i, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let luma = (0.2126 * Double(px[0]) + 0.7152 * Double(px[1]) + 0.0722 * Double(px[2])) / 255
        return 0.36 + 0.30 * luma
    }
}
