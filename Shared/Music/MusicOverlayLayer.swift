//  MusicOverlayLayer.swift — the music foreground, drawn as a CALayer tree at the display's
//  native scale above the Metal layer (Metal output is often reduced and nearest-upscaled,
//  so type there would pixelate). No SwiftUI: the saver, the live wallpaper, the in-app
//  previews and thumbnails (layer.render(in:)) all host the same layer. What it shows is
//  decided by MusicPresentation, the same for every host.
//
//  Two modes, both shown only while music is visible (playing, or paused within the linger) —
//  nothing playing is never an empty screen, just the screensaver:
//    • full — Full Screen music (and a legacy Now Playing style's foreground), per layout:
//        Album  (Apple Music full screen) artwork left, big type right;
//        Stage  (Spotify TV)              artwork centred, type below;
//        Cover  (artwork fills the screen) type bottom-left over the shader's scrim.
//      It fades with the renderer's backdrop (fullFadeSeconds).
//    • card — Corner: rounded artwork, title, artist and a thin bar drawn straight on the
//      scene over a feathered scrim that fades out with no edge — no box.
//  The player's name never shows on screen. Paused = the progress bar dims (and a small
//  pause glyph sits after the elapsed time, or where a stream's bar would be).
//
//  Song text is never cut off, in any layout (MusicText.fit): up to two balanced lines per
//  field, then slightly smaller (85 %), then a slow marquee on the last line — or, with Reduce
//  Motion, on the live wallpaper and in stills, a third line. The corner's column widens for
//  long text, and every block stays inside the screen's margins (and clear of a notch).
//
//  Type: SF Pro (Display for the large lines, Text for the small — the system font's own
//  optical sizes), Medium titles (Semibold only where a corner title gets small), Regular
//  for the rest; every line carries MusicText's soft two-layer shadow.
//
//  Hosts call `update(mode:music:settings:)` about once a second and whenever the mode or the
//  feed changes; between track changes that only moves the progress bar and the times.
//  Track changes cross-fade (the corner's artwork flips); Reduce Motion keeps only fades.
//  Main thread only.

import AppKit
import QuartzCore

final class MusicOverlayLayer: CALayer {
    struct Insets: Equatable {
        var top: CGFloat = 0, left: CGFloat = 0, bottom: CGFloat = 0, right: CGFloat = 0
    }

    enum Mode: Equatable {
        case hidden
        /// Full Screen music, or a legacy Now Playing style's foreground (its Layout / Show
        /// Album / Show Progress params).
        case full(MusicSceneOptions)
        /// Corner music over any style.
        case card(MusicSpec.Corner)
        /// The words as they're sung (LyricsLayer, in `MusicSpec.lyrics`' style).
        case lyrics
    }

    /// Screen areas to keep the type clear of, in points (menu bar and Dock on the wallpaper).
    /// Album centres its composition in the area inside them (and keeps its column within
    /// it); Stage centres its block in the area between them; the Cover type and the corner
    /// move off them.
    var safeInsets = Insets() { didSet { if safeInsets != oldValue { setNeedsLayout() } } }
    /// The camera housing's band at the top of a notched built-in display, in points (its
    /// safe-area top; 0 = no notch, or not a full-screen host). A top corner keeps out of it
    /// and out of the top 3 % of such a screen. MusicOverlayView sets it.
    var notch: CGFloat = 0 { didSet { if notch != oldValue { groupKey = nil; setNeedsLayout() } } }
    /// Accessibility Reduce Motion: no flips, no scaling, no marquee — fades only (a title too
    /// long to scroll takes a third line instead).
    var reduceMotion = MusicOverlayLayer.systemReduceMotion {
        didSet { if reduceMotion != oldValue { groupKey = nil; setNeedsLayout() } }
    }
    static var systemReduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    /// Accessibility Increase Contrast: the secondary lines (artist, album, times) at a higher
    /// opacity. nil = follow the system setting, read on every refresh, so turning it on applies
    /// within a host's tick (the saver reads it the same way — it's the process's NSWorkspace).
    var increaseContrast: Bool? {
        didSet { if increaseContrast != oldValue { groupKey = nil; setNeedsLayout() } }
    }
    static var systemIncreaseContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    /// Continuous decoration: the progress bar gliding between ticks and the marquee of a line
    /// too long to fit. It keeps WindowServer compositing every refresh, so the live wallpaper
    /// turns it off (progress steps once a second, a long title takes a third line instead) —
    /// as do stills (thumbnails); the screensaver keeps it.
    var ambientMotion = true {
        didSet { if ambientMotion != oldValue { groupKey = nil; setNeedsLayout() } }
    }
    /// Tools only: draw every marquee posed at this fraction of its travel (0 = resting at its
    /// start, 1 = at its end) as a still bitmap — a faithful frame of the live layer, which
    /// `render(in:)` can't capture (it ignores masks and animations). nil = live.
    static var stillMarqueePose: CGFloat?

    /// Tools: where the text and artwork landed (top-left points): "text" = a block's ink box,
    /// "marquee" = a scrolling line's viewport, "art", and "block" = the corner's whole block.
    var debugRects: [(kind: String, rect: CGRect)] { group?.debugRects ?? [] }
    /// A miniature of a real screen (the app's Screensaver hero, its still): the corner keeps
    /// its true share of the screen instead of the legibility floor a small preview of the
    /// saver itself gets (System Settings' thumbnail). Set before the first update.
    var trueScale = false { didSet { if trueScale != oldValue { groupKey = nil; setNeedsLayout() } } }

    /// Continuous decoration never needs the panel's full rate: at most 30 Hz, so a ProMotion
    /// display doesn't recomposite the overlay at 120 Hz over a 30 fps Metal background.
    static let decorationRate = CAFrameRateRange(minimum: 10, maximum: 30, preferred: 30)
    /// Full Screen fades in step with the renderer's backdrop (MetalRenderer.musicBackdropSeconds),
    /// choreographed so the type never ghosts over a still-sharp style: in, the foreground
    /// starts `fullFadeInDelay` after the backdrop and lands with it; out, it is gone in
    /// `fullFadeOutSeconds`, before the backdrop has cleared.
    static let fullFadeSeconds = MetalRenderer.musicBackdropSeconds
    static let fullFadeInDelay: Double = 0.35
    static let fullFadeOutSeconds: Double = 0.9

    /// The foreground's opacity `t` seconds into a full-screen fade in (0…1) — CA's
    /// ease-in-ease-out after the delay. Tools use it to draw frames of the transition.
    static func fullFadeInOpacity(at t: Double) -> Double {
        let k = min(max((t - fullFadeInDelay) / (fullFadeSeconds - fullFadeInDelay), 0), 1)
        return easeInEaseOut(k)
    }

    /// CAMediaTimingFunction(name: .easeInEaseOut) — cubic-bezier(0.42, 0, 0.58, 1) — at `k`.
    static func easeInEaseOut(_ k: Double) -> Double {
        var lo = 0.0, hi = 1.0
        for _ in 0..<32 {                                   // solve x(s) = k
            let s = (lo + hi) / 2
            let x = 3 * (1 - s) * (1 - s) * s * 0.42 + 3 * (1 - s) * s * s * 0.58 + s * s * s
            if x < k { lo = s } else { hi = s }
        }
        let s = (lo + hi) / 2
        return 3 * (1 - s) * s * s + s * s * s
    }

    private(set) var mode: Mode = .hidden
    private var music = MusicSnapshot.empty
    private var settings = MusicSpec()
    private var group: MusicOverlayGroup?
    private var groupKey: GroupKey?
    private var lyrics: LyricsLayer?
    /// Lyrics floating over the desktop (LyricSceneContext.overDesktop). Set before `update`.
    var overDesktop = false
    /// This display's part of lyrics that span several (nil: all of them are here). Set before `update`.
    var lyricsCanvas: LyricsCanvas?
    /// The Lyrics layout's Album Cover backdrop is drawn here, under the words (the app's own
    /// lyrics windows have one of theirs).
    var drawsGround = true
    private var ground: LyricsGround?

    /// True while something is on screen (hosts may stop ticking when false).
    var isShowing: Bool { group != nil || lyrics?.isShowing == true }
    /// Lyrics are moving: the host view calls `lyricsFrame` every refresh (MusicOverlayView).
    var wantsFrames: Bool { lyrics?.wantsFrames == true }
    /// Called when `wantsFrames` may have changed.
    var framesChanged: (() -> Void)?

    func lyricsFrame(now: Date = Date()) {
        clock = (now, CACurrentMediaTime())
        lyrics?.frame(now: now)
    }

    /// The time last drawn for, and when that was: a layout pass (drawing can bring one on)
    /// carries on from it, so a still of some other moment isn't posed for the present.
    private var clock: (now: Date, at: CFTimeInterval)?
    /// Tools: the artwork the arrangement on screen was built with (nil: none / placeholder).
    var shownArt: ObjectIdentifier? { groupKey?.art }

    override init() {
        super.init()
        masksToBounds = false
    }

    override init(layer: Any) { super.init(layer: layer) }

    required init?(coder: NSCoder) { super.init(coder: coder) }

    /// Never animate the overlay's own geometry (window resizes, scale changes).
    override func action(forKey event: String) -> CAAction? { NSNull() }

    /// - animated: false for one-off renders (thumbnails) — no transitions.
    func update(mode: Mode, music: MusicSnapshot, settings: MusicSpec, now: Date = Date(), animated: Bool = true) {
        self.mode = mode
        self.music = music
        self.settings = settings
        clock = (now, CACurrentMediaTime())
        refresh(now: now, animated: animated)
    }

    override func layoutSublayers() {
        super.layoutSublayers()
        refresh(now: clock.map { $0.now.addingTimeInterval(CACurrentMediaTime() - $0.at) } ?? Date(), animated: false)
    }

    // MARK: Resolve + transitions

    /// Something shows only while music is visible, in every mode.
    private func resolve(now: Date) -> MusicDisplay? {
        guard mode != .hidden, mode != .lyrics, music.isVisible(settings: settings, at: now) else { return nil }
        return MusicDisplay(mode: mode, music: music)
    }

    private func refresh(now: Date, animated: Bool) {
        guard bounds.width > 1, bounds.height > 1 else { return }
        refreshLyrics(now: now, animated: animated)
        let display = resolve(now: now)
        let cardSize = settings.cardSizePreference
        let contrast = increaseContrast ?? Self.systemIncreaseContrast
        let key = display.map { GroupKey($0, size: bounds.size, scale: contentsScale, insets: safeInsets,
                                         cardSize: cardSize, contrast: contrast) }
        // Nothing showing and nothing to show (a host's 1 Hz tick while music is off): no
        // transaction at all. (An unanimated update still sweeps leftovers below.)
        if display == nil, group == nil, groupKey == nil, animated || (sublayers ?? []).allSatisfy({ $0 === lyrics }) { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        if key == groupKey, let g = group, let d = display {
            g.tick(d, now: now, animated: animated)
            return
        }
        let old = group, oldKey = groupKey
        group = nil
        groupKey = key
        // An unanimated update also drops groups still fading out from earlier changes.
        if !animated {
            for l in sublayers ?? [] where l !== old && l !== lyrics && l !== ground { l.removeFromSuperlayer() }
        }
        if let d = display, let key {
            let g = MusicOverlayGroup(d, bounds: bounds, insets: safeInsets, scale: contentsScale,
                                      reduceMotion: reduceMotion, ambient: ambientMotion, cardSize: cardSize,
                                      trueScale: trueScale, notch: notch, contrast: contrast)
            g.tick(d, now: now, animated: false)
            addSublayer(g)
            group = g
            if animated, let oldKey { animateIn(g, from: oldKey, to: key) }
            else if animated { g.appear(reduceMotion: reduceMotion) }
        }
        guard let old else { return }
        let structural = oldKey?.size != key?.size || oldKey?.scale != key?.scale || oldKey?.insets != key?.insets
            || oldKey?.cardSize != key?.cardSize
        if animated && !structural {
            old.disappear(trackChange: key.map { oldKey?.isTrackChange(to: $0) ?? false } ?? false,
                          reduceMotion: reduceMotion)
        } else {
            old.removeFromSuperlayer()
        }
    }

    private func refreshLyrics(now: Date, animated: Bool) {
        defer { framesChanged?() }
        guard mode == .lyrics, let state = music.state, music.isVisible(settings: settings, at: now) else {
            lyrics?.hide(animated: animated)
            ground?.set(.none, art: nil, animated: animated)
            return
        }
        let host = lyrics ?? LyricsLayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        if host.superlayer == nil { addSublayer(host); lyrics = host }
        // On a span the layer is a window onto the whole scene: its bounds are this display's part.
        let whole = lyricsCanvas.map { CGRect(origin: .zero, size: $0.size) } ?? bounds, part = lyricsCanvas?.part ?? bounds
        let kx = bounds.width / max(part.width, 1), ky = bounds.height / max(part.height, 1)
        let grow = CGAffineTransform(scaleX: kx, y: ky)
        if host.bounds != part { host.bounds = part }
        if host.affineTransform() != grow { host.setAffineTransform(grow) }
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        if host.position != middle { host.position = middle }
        if host.masksToBounds != (lyricsCanvas != nil) { host.masksToBounds = lyricsCanvas != nil }
        let spec = settings.lyricsSettings
        let cover = drawsGround && spec.backdropPreference == .cover && !spec.stylePreference.isItsOwnBackdrop
        if cover || ground != nil {
            let g = ground ?? LyricsGround()
            if g.superlayer == nil { insertSublayer(g, below: host); ground = g }
            if g.frame != bounds { g.frame = bounds }
            g.span = lyricsCanvas
            g.set(cover ? .cover : .none, art: music.artwork, animated: animated)
        }
        let u = MusicGeometry.unit(bounds.size), margin = 0.05 * u
        let i = safeInsets
        let safe = lyricsCanvas?.safe ?? CGRect(x: i.left + margin, y: i.bottom + margin, width: bounds.width - i.left - i.right - 2 * margin,
                                               height: bounds.height - i.bottom - max(i.top, notch) - 2 * margin)
        let song = state.trackID ?? "\(state.title ?? "")\u{1F}\(state.artist ?? "")"
        let style = spec.stylePreference, usesArt = style.takesArtwork || drawsGround && spec.blursCover
        let context = LyricSceneContext(
            size: whole.size, safe: safe, scale: contentsScale * max(kx, ky),
            colors: spec.colors(palette: spec.matchesCover ? music.palette : []),
            font: spec.fontPreference, typeScale: CGFloat(spec.scale), icons: spec.showsIcons,
            reduceMotion: reduceMotion, seed: LyricsSeed.of(song), title: state.title ?? "", artist: state.artist ?? "",
            artwork: usesArt ? music.artwork : nil, palette: usesArt ? music.palette : [], overDesktop: overDesktop)
        host.show(.init(song: song, style: style, context: context, track: music.lyrics),
                  state: state, now: now, animated: animated)
    }

    private func animateIn(_ g: MusicOverlayGroup, from old: GroupKey, to new: GroupKey) {
        if old.isTrackChange(to: new) {
            g.arriveAsNewTrack(reduceMotion: reduceMotion)
        } else {
            g.appear(reduceMotion: reduceMotion)
        }
    }

    /// What forces a rebuild (anything else updates in place).
    private struct GroupKey: Equatable {
        var mode: Mode
        var track: String
        var art: ObjectIdentifier?
        /// The text and the bar are laid out once per group, so metadata that changes under
        /// the same track id (a stream's next song title, a late-arriving album, a duration
        /// filled in later) must rebuild too — or the screen keeps the old words.
        var title: String
        var artist: String
        var album: String
        var hasDuration: Bool
        var size: CGSize
        var scale: CGFloat
        var insets: Insets
        /// Corner only (nil otherwise, so a size change never rebuilds a full layout).
        var cardSize: MusicSpec.CardSize?
        /// Increase Contrast (a change cross-fades to the new opacities).
        var contrast: Bool

        init(_ d: MusicDisplay, size: CGSize, scale: CGFloat, insets: Insets, cardSize: MusicSpec.CardSize,
             contrast: Bool) {
            mode = d.mode; track = d.trackKey
            art = d.art.map { ObjectIdentifier($0) }
            title = d.title; artist = d.artist; album = d.album; hasDuration = d.hasDuration
            self.size = size; self.scale = scale; self.insets = insets
            if case .card = d.mode { self.cardSize = cardSize }
            self.contrast = contrast
        }

        /// Same place, same mode, a different song (or new artwork for it) — a stream's next
        /// song keeps its id but changes title/artist. A late album or duration only refreshes.
        func isTrackChange(to n: GroupKey) -> Bool {
            mode == n.mode && (track != n.track || art != n.art || title != n.title || artist != n.artist)
                && size == n.size && scale == n.scale
        }
    }
}

// MARK: - What to show

/// The overlay's resolved content for one moment.
struct MusicDisplay {
    var mode: MusicOverlayLayer.Mode
    var state: MusicState?
    var art: CGImage?
    var title: String
    var artist: String
    var album: String
    var playing: Bool

    init(mode: MusicOverlayLayer.Mode, music: MusicSnapshot) {
        self.mode = mode
        state = music.state
        art = music.artwork
        title = state?.title ?? ""
        artist = state?.artist ?? ""
        album = state?.album ?? ""
        playing = state?.isPlaying ?? false
    }

    var trackKey: String { state?.trackID ?? "\(title)\u{1F}\(artist)\u{1F}\(album)" }

    /// A stream (no duration) has no bar.
    var hasDuration: Bool { (state?.duration ?? 0) > 0 }
}
