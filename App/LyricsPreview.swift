//  LyricsPreview.swift — the lyrics styles in the app's own chrome. LyricsPreviewView plays the
//  song that's on, in time with it (as the screensaver does: the same LyricsLayer), or, with
//  nothing on, the sample song (LyricsSample; our own verse until it's here). LyricsStills are
//  the style tiles' pictures, always the sample. Nothing here reads a player, a file or the network.

import SwiftUI
import AppKit
import QuartzCore

extension LyricsStyle {
    /// The second of the demo verse that shows the style best: a line mostly sung, with enough
    /// before it for the styles that pile lines up. The tiles and the Reduce Motion still hold
    /// it; the verse starts from it.
    var tellingMoment: Double {
        switch self {
        case .drift, .stack, .zoom, .expand, .tiles, .roam, .slices, .orbit: return 7.4
        case .lens: return 4.7
        case .terminal, .branch, .web, .constellation, .sky: return 10.7
        case .thread: return 17.2
        case .payments, .walk, .notices: return 20.2
        }
    }

    /// The style `by` places on in the gallery's order, round and round.
    func stepped(_ by: Int) -> LyricsStyle {
        let all = Self.allCases, i = all.firstIndex(of: self) ?? 0
        return all[((i + by) % all.count + all.count) % all.count]
    }
}

/// How the words look.
struct LyricsLook: Equatable {
    var style: LyricsStyle
    var colors = LyricsSpec().colors(palette: LyricsDemo.palette)
    var font = LyricsFont.system
    var typeScale: CGFloat = 1
    var icons = true
    /// Shown as it floats over the desktop (a cover stays a card), not as the screen itself.
    var overDesktop = false
    /// The style paints the cover's colours behind its words (LyricsSpec.blursCover).
    var paintsBackdrop = false

    func context(_ song: LyricsSong, size: CGSize, scale: CGFloat, reduceMotion: Bool) -> LyricSceneContext {
        let m = 0.05 * MusicGeometry.unit(size), usesArt = style.takesArtwork || paintsBackdrop && !overDesktop
        return LyricSceneContext(
            size: size, safe: CGRect(origin: .zero, size: size).insetBy(dx: m, dy: m), scale: scale,
            colors: colors, font: font, typeScale: typeScale, icons: icons, reduceMotion: reduceMotion,
            seed: LyricsSeed.of(song.id), title: song.state.title ?? "", artist: song.state.artist ?? "",
            artwork: usesArt ? song.artwork : nil, palette: usesArt ? song.state.palette ?? [] : [],
            overDesktop: overDesktop)
    }
}

/// What the preview plays: a song where it is now, or the sample.
struct LyricsSong: Equatable {
    /// nil while the lyrics are looked up (its title holds the screen).
    var track: LyricsTrack?
    var state: MusicState
    var artwork: CGImage?
    /// A sample: it keeps its own clock, round and round, rather than a player's.
    var isVerse = false
    /// How long the sample is before it starts over.
    var length = LyricsDemo.duration

    /// As the overlay names it: the same song draws the same picture.
    var id: String { state.trackID ?? "\(state.title ?? "")\u{1F}\(state.artist ?? "")" }

    static let verse = LyricsSong(track: LyricsDemo.track,
                                  state: MusicState(title: LyricsDemo.title, artist: LyricsDemo.artist, position: 0,
                                                    positionAt: 0, isPlaying: true, palette: LyricsDemo.palette),
                                  artwork: LyricsDemo.artwork, isVerse: true)

    /// The second of a sample that shows `style` best, and that it starts from: the last word of
    /// the line `LyricsStyle.tellingMoment` falls in.
    func telling(_ style: LyricsStyle) -> Double {
        guard self != .verse, let lines = track?.lines, !lines.isEmpty else { return style.tellingMoment }
        let verse = LyricsDemo.track.lines
        let line = lines[min(verse.lastIndex { $0.start <= style.tellingMoment } ?? 0, lines.count - 1)]
        return (line.words.last?.start ?? line.start) + 0.05
    }

    /// A moment to hold in `style` with Reduce Motion on: a few lines in, the line nearly sung.
    func stillMoment(_ style: LyricsStyle) -> Double {
        if isVerse { return telling(style) }
        guard let lines = track?.lines, !lines.isEmpty else { return 0 }
        return (lines[min(3, lines.count - 1)].words.last?.start ?? 0) + 0.05
    }
}

// MARK: - The preview

/// `song` in `look`, over nothing (the backdrop is the caller's). Moves at 30 fps, only while
/// it's on screen in the active window and the song plays; `still` holds one telling moment.
struct LyricsPreviewView: NSViewRepresentable {
    let look: LyricsLook
    let song: LyricsSong
    var still = false

    func makeNSView(context: Context) -> LyricsPreviewHost { LyricsPreviewHost(look: look, song: song, still: still) }
    func updateNSView(_ v: LyricsPreviewHost, context: Context) { v.set(look: look, song: song, still: still) }
    static func dismantleNSView(_ v: LyricsPreviewHost, coordinator: ()) { v.stop() }
}

final class LyricsPreviewHost: NSView {
    private var look: LyricsLook
    private var song: LyricsSong
    private var still: Bool
    /// The very layer the screensaver shows lyrics with.
    private let lyrics = LyricsLayer()
    /// The verse's place in seconds: it only moves while it's playing, so a pause never skips.
    private var verseTime: Double
    private var link: CADisplayLink?
    private var lastTick: Double?
    private var observers: [NSObjectProtocol] = []

    static let fps: Float = 30

    init(look: LyricsLook, song: LyricsSong, still: Bool) {
        self.look = look
        self.song = song
        self.still = still
        verseTime = song.telling(look.style)
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }
    required init?(coder: NSCoder) { fatalError("not from a nib") }
    deinit { link?.invalidate(); observers.forEach(NotificationCenter.default.removeObserver) }

    /// Moving right now (its display link runs).
    var isPlaying: Bool { link != nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func isAccessibilityElement() -> Bool { false }

    func set(look l: LyricsLook, song s: LyricsSong, still st: Bool) {
        guard l != look || s != song || st != still else { return }
        if l.style != look.style || s.isVerse != song.isVerse || (s.isVerse && s.id != song.id) { verseTime = s.telling(l.style) }
        // A new style or song cross-fades; a dragged slider or colour just follows.
        let fades = l.style != look.style || s.id != song.id || s.track != song.track
        look = l
        song = s
        still = st
        show(animated: fades)
        sync()
    }

    // MARK: Drawing

    override func layout() {
        super.layout()
        show(animated: false)
        sync()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        show(animated: false)
    }

    private func show(animated: Bool) {
        guard bounds.width >= 1, bounds.height >= 1 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        lyrics.frame = bounds
        if still {
            lyrics.removeFromSuperlayer()     // `draw` paints the one frame
            needsDisplay = true
        } else if lyrics.superlayer == nil {
            layer?.addSublayer(lyrics)
            needsDisplay = true               // clear a still that was there
        }
        let context = look.context(song, size: bounds.size, scale: window?.backingScaleFactor ?? 2, reduceMotion: still)
        lyrics.show(.init(song: song.id, style: look.style, context: context, track: song.track),
                    state: shownState, now: moment, animated: animated && !still)
        seam()
    }

    /// The song's clock; for a still, one stopped at its telling moment.
    private var shownState: MusicState {
        guard still else { return song.state }
        var s = song.state
        s.isPlaying = false
        s.position = song.stillMoment(look.style)
        s.duration = nil
        s.lyricsOffset = nil
        return s
    }

    /// Now, by the song's clock; the verse's runs on its own (its state starts at the epoch).
    private var moment: Date { song.isVerse ? Date(timeIntervalSince1970: verseTime) : Date() }

    /// The verse ends and starts over behind a short dip, not a jump cut.
    private func seam() {
        let o = !song.isVerse || still ? 1
            : min(LyricsEase.ramp(verseTime, from: 0, 0.3), 1 - LyricsEase.ramp(verseTime, from: song.length - 0.5, 0.5))
        if Double(lyrics.opacity) != o { lyrics.opacity = Float(o) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard still, let c = NSGraphicsContext.current?.cgContext else { return }
        lyrics.render(in: c)
    }

    // MARK: Playing

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        stopLink()                  // it belongs to the old window's display
        guard let window else { return }
        var watch: [(Notification.Name, AnyObject?)] = [
            (NSWindow.didChangeOcclusionStateNotification, window),
            (NSWindow.didBecomeKeyNotification, nil), (NSWindow.didResignKeyNotification, nil),
            (NSWindow.didBecomeMainNotification, nil), (NSWindow.didResignMainNotification, nil),
            (NSApplication.didBecomeActiveNotification, nil), (NSApplication.didResignActiveNotification, nil),
        ]
        if let clip = enclosingScrollView?.contentView {            // scrolled away
            clip.postsBoundsChangedNotifications = true
            watch.append((NSView.boundsDidChangeNotification, clip))
        }
        for (name, object) in watch {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.sync() }
            })
        }
        show(animated: false)
        sync()
    }

    /// On screen, in the window being used (Settings is a sheet: its parent stays main, also
    /// while the colour panel is open), with something that moves.
    private var shouldPlay: Bool {
        guard !still, lyrics.wantsFrames, let window, NSApp.isActive, !isHiddenOrHasHiddenAncestor else { return false }
        return window.occlusionState.contains(.visible) && !visibleRect.isEmpty
            && (window.isKeyWindow || window.isMainWindow || window.sheetParent?.isMainWindow == true)
    }

    private func sync() {
        guard shouldPlay else { stopLink(); return }
        guard link == nil else { return }
        let l = displayLink(target: self, selector: #selector(tick))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: Self.fps, preferred: Self.fps)
        l.add(to: .main, forMode: .common)
        link = l
    }

    private func stopLink() {
        link?.invalidate()
        link = nil
        lastTick = nil
    }

    func stop() {
        stopLink()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.targetTimestamp
        // (a display that can't honour the range still gets at most 30 a second)
        if let last = lastTick, now - last < 0.9 / Double(Self.fps) { return }
        advance(by: lastTick.map { min(now - $0, 0.1) } ?? 0)
        lastTick = now
    }

    /// Pose the next frame: the song's own time, or the verse `dt` seconds on, looping.
    func advance(by dt: Double) {
        if song.isVerse { verseTime = (verseTime + dt).truncatingRemainder(dividingBy: song.length) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        lyrics.frame(now: moment)
        seam()
        CATransaction.commit()
    }
}

// MARK: - The tiles' pictures

/// Each style's telling moment as a picture, in the sample cover's colours on black. Drawn one a
/// turn of the run loop, the first time the tiles show, and again when the sample song arrives.
final class LyricsStills: ObservableObject {
    static let shared = LyricsStills()
    @Published private(set) var images: [LyricsStyle: CGImage] = [:]
    private var loading = false
    /// What the pictures are of, and the styles drawn of it so far.
    private var song = LyricsSong.verse
    private var drawn: Set<LyricsStyle> = []

    /// Laid out at this size and drawn at `scale` pixels a point: a Settings tile on a 2× display.
    private static let size = CGSize(width: 480, height: 300), scale: CGFloat = 0.8

    func load(_ s: LyricsSong) {
        if s != song { song = s; drawn = [] }     // the old pictures stay until theirs is ready
        guard !loading else { return }
        loading = true
        next()
    }

    private func next() {
        guard let style = LyricsStyle.allCases.first(where: { !drawn.contains($0) }) else { loading = false; return }
        DispatchQueue.main.async { [self] in
            let of = song
            let look = LyricsLook(style: style, colors: LyricsSpec().colors(palette: of.state.palette ?? []), paintsBackdrop: style.blursArtwork)
            guard let image = Self.draw(look, of) else { loading = false; return }
            images[style] = image
            drawn.insert(style)
            next()
        }
    }

    static func draw(_ look: LyricsLook, _ song: LyricsSong) -> CGImage? {
        guard let track = song.track else { return nil }
        // (Without motion a phone's screen fills a page at a time: too often one line on its own.)
        let context = look.context(song, size: size, scale: scale, reduceMotion: look.style.family != .phone)
        let s = LyricScene.make(look.style, track: track, context: context)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        s.render(at: song.telling(look.style))
        CATransaction.commit()
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let c = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(CGColor(gray: 0, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: c.width, height: c.height))
        c.scaleBy(x: scale, y: scale)
        s.root.render(in: c)
        return c.makeImage()
    }
}
