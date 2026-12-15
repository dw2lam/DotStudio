//  FramePacing.swift — frame-rate rules shared by the screensaver (Saver/DotSaverView) and the
//  live wallpaper (App/WallpaperPower's WallpaperPacing forwards here), and StepClock: the time a
//  style that steps its own time (Bloom's 24 fps cadence) is drawn at.

import Foundation

enum FramePacing {
    /// The rate a style steps its own time at, whatever rate it is drawn at (Bloom keeps a
    /// 24 fps film cadence: Bloom_funcs.h), else nil. See `rate(target:step:refresh:)`.
    static func steppedFPS(_ preset: Preset) -> Double? {
        guard let first = preset.effects.first(where: \.enabled) else { return nil }
        if first.kind == .custom, let id = first.custom?.id {
            return CustomScenes.knownManifest(id: id)?.steppedFPS      // "stepped": true in its manifest
        }
        return first.kind == .flowerBloom || first.kind == .waddle ? 24 : nil
    }

    /// The draw rate for `target` fps on a `refresh` Hz display.
    ///
    /// A style that steps its own time at `step` fps:
    /// - when the budget allows that many (`target ≥ step`), the slowest exact divisor of the
    ///   refresh at or above it — 24 on 120 Hz, 30 on 60 Hz, 25 on 50 Hz — so no step is ever
    ///   skipped (20 on 60 Hz would drop one in six) and none is drawn twice over for nothing
    ///   (Smooth's 120);
    /// - below that (Low Power, the battery's Efficient), the fastest rate that is both an exact
    ///   divisor of the refresh and a whole fraction of the step rate, within the budget — 12 for
    ///   24 fps steps on 60, 120 or 144 Hz: every draw then advances exactly two steps (the film
    ///   cadence "on twos"). 15 (the Low Power budget) would advance 1.6 steps a draw, dropping
    ///   steps irregularly (2, 1, 2, 2, 1…), a visible stutter. With no such rate (24 fps steps on
    ///   50 Hz) the plain divisor rule applies.
    /// Anything else: `divisorRate`.
    static func rate(target: Double, step: Double?, refresh: Double) -> Double {
        guard let step, step > 0, refresh > 0, target > 0 else {
            return divisorRate(target: target, refresh: refresh)
        }
        if target >= step - 0.01 {
            return refresh / max((refresh / step + 1e-6).rounded(.down), 1)
        }
        // step / k for k = 2, 3…: the first within the budget that divides the refresh (and
        // not below half the budget: past that, uneven steps beat a slide show)
        var k = max((step / target - 1e-6).rounded(.up), 2)
        while step / k >= target * 0.5 - 1e-6 {
            let r = step / k, n = refresh / r
            if abs(n - n.rounded()) < 1e-6 { return r }
            k += 1
        }
        return divisorRate(target: target, refresh: refresh)
    }

    /// The exact divisor of `refresh` closest to `target` (30 on 60/120 Hz, 25 on 50 Hz,
    /// 36 on 144 Hz...), so every frame is held for the same number of refreshes.
    static func divisorRate(target: Double, refresh: Double) -> Double {
        guard refresh > 0 else { return target }
        let n = max((refresh / max(target, 1)).rounded(), 1)
        return refresh / n
    }

    /// The fastest exact divisor of `refresh` at or under `target`: 60 for 120 on a 60 Hz panel
    /// (the refresh itself is the most it can show), 60 for 90 or 100 on 120 Hz (90 would hold
    /// frames for 1 and 2 refreshes in turn), 20 for 24 on 60 Hz, 30 for 50 on 60 Hz.
    static func divisorAtMost(target: Double, refresh: Double) -> Double {
        guard refresh > 0, target > 0, target.isFinite else { return refresh > 0 ? refresh : target }
        let n = max((refresh / target - 1e-6).rounded(.up), 1)
        return refresh / n
    }

    /// The screensaver's frame rate on a `refresh` Hz display: the style's `target` (Auto: the
    /// Power Saving limit) within the power `budget`, ALWAYS snapped to an exact divisor of THIS
    /// display's refresh — never above it (`divisorAtMost`), whether or not a budget applies.
    /// Unsnapped, an Auto style asked the host for 120 fps on a 60 Hz panel: the frames queued up,
    /// the layer ran out of drawables, and nextDrawable blocked the one main thread every
    /// display's saver draws on, stalling all of them; and 50 on 60 Hz judders.
    /// A stepped style (Bloom's 24 fps) follows `rate` (24 on 120 Hz, 30 on 60 Hz, 12 under 15).
    static func saverRate(target: Double, budget: Double, step: Double?, refresh: Double) -> Double {
        let capped = min(max(target, 1), budget)
        if let step { return rate(target: capped, step: step, refresh: refresh) }
        return divisorAtMost(target: capped, refresh: refresh)
    }
}

/// The screensaver's frame clock: each frame's presentation time on a grid of the frame
/// interval, so the scene time advances by exactly one interval a frame however late the host's
/// timer fires or however long the displays drawn before it on the shared main thread took.
///
/// The grid is host time / interval from host time zero, the same for every view in the process.
/// A tick maps to a grid point by the view's phase — where its least-late ticks fall between grid
/// points (a timer is late, never early): a tick up to 0.9 of an interval late keeps its own point,
/// so timer jitter never flips a frame between two; a fire the timer skipped advances two. A tick
/// that would land on or before the last frame's point (the view's first tick was a late one)
/// takes the next and moves the phase there. Should the points ever run more than two intervals
/// ahead of the clock, one frame keeps the last point (a held frame, not a backward step).
/// A new view starts on the point another view at the same rate just drew, when one ticked within
/// half an interval (the host fires every display's timer in the same pass): displays at the same
/// rate draw the same t at the same frame (lockstep). The time handed out is one interval ahead
/// (the frame reaches the screen at the next refresh, as a display link's targetTimestamp).
/// Main thread only (the saver's): `peers` is shared by every view in the process.
struct FrameGrid {
    private var index: Int64?
    private var phase: Double = 0
    private var interval: Double = 0
    /// Ticks moved onto the next point (bunched up behind a late one): diagnostics.
    private(set) var resyncs = 0
    /// The last point drawn at each rate, and when (host time): for a new view's first point.
    private static var peers: [Double: (index: Int64, at: Double)] = [:]

    mutating func reset() { index = nil }

    /// The presentation time for a frame drawn at host time `now`, paced every `interval` seconds.
    mutating func time(now: Double, interval iv: Double) -> Double {
        guard iv > 0, iv.isFinite, now.isFinite else { return now }
        if iv != interval { interval = iv; index = nil }
        let x = now / iv
        var k: Int64
        if let last = index {
            k = Int64((x - phase + 0.1).rounded(.down))
            if Double(last) - x > 2 {
                k = last                                   // far ahead of the clock: hold one
                phase += 1
                resyncs += 1
            } else if k <= last {
                k = last + 1
                phase = min(phase, x - Double(k))
                resyncs += 1
            } else {
                // Follow the least-late ticks: down at once, up slowly (a host that re-arms its
                // timer after each frame drifts later; a one-off late tick barely moves it).
                let p = x - Double(k)
                phase = p < phase ? p : phase + 0.02 * (p - phase)
            }
        } else {
            if let peer = Self.peers[iv], abs(now - peer.at) < iv / 2 {
                k = peer.index
            } else {
                k = Int64(x.rounded(.down))
            }
            phase = x - Double(k)
        }
        index = k
        Self.peers[iv] = (k, now)
        return Double(k + 1) * iv
    }
}

/// The scene time a stepped style (FramePacing.steppedFPS) is drawn at, so its steps land evenly
/// on the draws.
///
/// The shader shows step ⌊t·rate⌋. Drawn at exactly the step rate (24 a second on 120 Hz, the
/// saver's 24 on battery) or a whole fraction of it (12 in Low Power), a draw whose time falls
/// near a step boundary shows the step before or after it depending on a millisecond of jitter
/// in when it was encoded: a step drawn twice, then one skipped. So each draw is placed mid-step:
/// the clock keeps a phase (in steps, within ±½) and, while draws arrive a whole number of steps
/// apart (their cadence, smoothed over the last few, within 0.1 of it) and one lands within 0.2
/// of a boundary, moves the phase so it lands in the middle — without changing the step that
/// draw shows. Draws at any other cadence (30 on 60 Hz: 0.8 steps apart) never move it, and
/// can't skip a step: they advance less than one. The time handed to the shader is the middle
/// of the step, which a Float t resolves exactly however long the scene has run.
///
/// Hosts pass the frame's presentation time where they know it (the wallpaper: its display
/// link's targetTimestamp), which removes the jitter outright; the saver, driven by the host's
/// timer, passes the time it encodes at, and the phase lock absorbs the jitter.
struct StepClock {
    /// Steps added to t·rate before flooring, in (−½, ½].
    private(set) var phase: Double = 0
    private var lastAt: Double?
    /// Steps between draws, smoothed (nil until two draws).
    private var cadence: Double?

    /// Forget the draw cadence (a new style, a pause): the next draws don't move the phase.
    mutating func reset() { lastAt = nil; cadence = nil }

    /// The scene time to draw: the middle of the step `t` (scene seconds) falls in, for a draw
    /// presented at host time `at` (seconds).
    mutating func time(_ t: Double, rate: Double, at: Double) -> Double {
        guard rate > 0, t.isFinite else { return t }
        let x = t * rate + phase
        let n = x.rounded(.down)
        if let last = lastAt {
            let apart = (at - last) * rate                 // steps between this draw and the last
            let c = cadence.map { abs(apart - $0) > 0.5 ? apart : $0 + 0.25 * (apart - $0) } ?? apart
            cadence = c
            let whole = c.rounded(), f = x - n
            if whole >= 1, abs(c - whole) < 0.1, f < 0.2 || f > 0.8 {
                phase += 0.5 - f                           // this draw mid-step (still step n)
                if phase > 0.5 { phase -= 1 } else if phase <= -0.5 { phase += 1 }
            }
        }
        lastAt = at
        return (n + 0.5) / rate
    }
}
