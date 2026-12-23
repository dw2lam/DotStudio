//  MetalRendererSky.swift — the clock, the sun and the moon the scenes read (pure functions).

import Foundation
import simd

extension MetalRenderer {
    // MARK: Astronomy (Universe effect)

    /// Local wall-clock time + date for clock/time-aware scenes (see FXUniforms.clock/.date).
    static func wallClock(_ now: Date = Date()) -> (simd_float4, simd_float4) {
        var day: DayOfYear?
        return wallClock(now, day: &day)
    }

    /// A calendar day and its day of the year (what `ordinality` gave for it).
    struct DayOfYear { var year: Int, month: Int, day: Int, doy: Float }
    private static let wallComponents: Set<Calendar.Component> = [.year, .month, .day, .hour, .minute, .second, .nanosecond, .weekday]

    /// wallClock, reusing `day`'s day of the year while `now` falls on that calendar day.
    ///
    /// Each field keeps its whole part exact: floor(hour) is the hour, floor(minute) the minute,
    /// floor(second) the second, at every instant. Worked out in Double and rounded once — but a
    /// Float of h + 59.99999/60 rounds UP to h + 1 (the last few ms of every hour read as the next
    /// hour: "1:59" at 12:59:59.999), so each is held below its next whole number.
    static func wallClock(_ now: Date, day: inout DayOfYear?) -> (simd_float4, simd_float4) {
        let cal = Calendar.current
        let c = cal.dateComponents(wallComponents, from: now)
        let s = c.second ?? 0, m = c.minute ?? 0, h = c.hour ?? 0
        let secD = Double(s) + Double(c.nanosecond ?? 0) / 1e9
        let minD = Double(m) + secD / 60
        func below(_ v: Double, _ whole: Int) -> Float {
            Swift.min(Swift.max(Float(v), Float(whole)), Float(whole + 1).nextDown)
        }
        let sec = below(secD, s)
        let min = below(minD, m)
        let hour = below(Double(h) + minD / 60, h)
        let y = c.year ?? 2026, mo = c.month ?? 1, d = c.day ?? 1
        let doy: Float
        if let k = day, k.year == y, k.month == mo, k.day == d { doy = k.doy } else {
            doy = Float(cal.ordinality(of: .day, in: .year, for: now) ?? 1)
            day = DayOfYear(year: y, month: mo, day: d, doy: doy)
        }
        return (simd_float4(hour, min, sec, Float(c.weekday ?? 1)),
                simd_float4(Float(y), Float(mo), Float(d), doy))
    }

    /// Live sun direction (view space) + the user's longitude, from the wall clock and
    /// the Mac's time zone — no Location permission needed.
    static func astro(location: (lat: Double, lon: Double)?, at now: Date = Date()) -> (sun: simd_float3, userLon: Float, userLat: Float, hasLoc: Bool) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let c = cal.dateComponents([.hour, .minute, .second], from: now)
        let utcH = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60.0 + Double(c.second ?? 0) / 3600.0
        let doy = Double(cal.ordinality(of: .day, in: .year, for: now) ?? 1)
        let decl = 23.44 * .pi / 180.0 * sin(2.0 * .pi * (284.0 + doy) / 365.0)   // solar declination
        let subLon = (12.0 - utcH) * 15.0 * .pi / 180.0                            // subsolar longitude
        // Longitude from the resolved location, else from the Mac's time zone.
        let userLonDeg = location?.lon ?? (Double(TimeZone.current.secondsFromGMT()) / 3600.0 * 15.0)
        let userLon = userLonDeg * .pi / 180.0
        let userLat = (location?.lat ?? 0.0) * .pi / 180.0
        let rel = subLon - userLon
        let sun = simd_float3(Float(cos(decl) * sin(rel)), Float(sin(decl)), Float(cos(decl) * cos(rel)))
        return (sun, Float(userLon), Float(userLat), location != nil)
    }

    /// Solar elevation (radians) at the user's location right now, derived from
    /// astro()'s sun vector: sin(alt) = sinφ·sun.y + cosφ·sun.z. Negative below the
    /// horizon; −0.833° is conventional sunset (refraction + solar radius).
    static func solarElevation(location: (lat: Double, lon: Double)?, at now: Date = Date()) -> Double {
        let a = astro(location: location, at: now)
        let s = Double(sin(a.userLat)) * Double(a.sun.y) + Double(cos(a.userLat)) * Double(a.sun.z)
        return asin(max(-1, min(1, s)))
    }

    // MARK: Live sky ("Follow the Sun": Ocean Horizon, Shallows, Pleats, Dichroic, Zen Garden; Window Light;
    // StandBy's Auto night mode, Chronometer's Auto lume; Meadow, which always has a sky: fixedSky)

    /// Fills u.sun / u.moon / u.sky for a scene following the real sun (Ocean Horizon, Shallows,
    /// Pleats, Dichroic, Zen Garden in "Follow the Sun", Window Light following the sun); leaves
    /// them zero for anything else. Time Lapse (minutes per simulated day, 0 = real time) runs the
    /// clock forward by `lapseClock` (MetalRenderer.lapseClock: seconds that never wrap, so the
    /// simulated hour runs on smoothly across the hourly wrap of t — see lapseHour / lapseDate).
    static func fillLiveSky(_ u: inout FXUniforms, inst: EffectInstance, now: Date, lapseClock: Double,
                            location: (lat: Double, lon: Double)?) {
        let live: Bool
        switch inst.kind {                       // (a switch: no array built every pass)
        case .oceanHorizon, .shallows, .pleats, .dichroic, .sandGarden: live = (inst.params["live"] ?? 0) > 0.5
        case .windowLight: live = (inst.params["follow"] ?? 1) > 0.5
        case .standbyClock: live = Int(saturating: inst.params["night"] ?? 0, .toNearestOrAwayFromZero) == 0   // Night Mode: Auto
        case .watchClock: live = (inst.params["lume"] ?? 0) < 0.5                     // Lume: Auto
        case .meadow:                            // always a sky: the real one, or a fixed hour's
            live = (inst.params["live"] ?? 1) > 0.5
            if !live {
                let s = fixedSky(hour: lapseHour(hour: inst.params["hour"] ?? 15.5, lapse: inst.params["lapse"] ?? 0,
                                                 lapseClock: lapseClock))
                u.sun = s.sun; u.moon = s.moon; u.sky = s.sky
                return
            }
        default: live = false
        }
        guard live else { return }
        let s = liveSky(at: lapseDate(now: now, lapse: inst.params["lapse"] ?? 0, lapseClock: lapseClock), location: location)
        u.sun = s.sun; u.moon = s.moon; u.sky = s.sky
    }

    /// Meadow's fixed Time of Day under Time Lapse (`lapse` minutes a simulated day; 0 = none):
    /// the simulated hour, 0 ..< 24, at `lapseClock` seconds. Reduced in Double, so it is
    /// continuous for any lapse rate however large the clock (epoch seconds on the wall clock).
    static func lapseHour(hour: Double, lapse: Double, lapseClock: Double) -> Double {
        let rate = lapse > 0.05 ? 24.0 / (lapse * 60.0) : 0.0          // simulated h per s
        let h = (hour + (lapseClock * rate).truncatingRemainder(dividingBy: 24)).truncatingRemainder(dividingBy: 24)
        return h < 0 ? h + 24 : h
    }

    /// Whole days the Follow the Sun lapse's offset from now wraps at: the Metonic cycle (235
    /// lunations ≈ 19 years), so the jump back — once every 19 simulated years — keeps the time of
    /// day exactly and the season and the moon's phase to within half a day.
    static let lapseCycle: Double = 6940 * 86400

    /// Follow the Sun under Time Lapse: the simulated instant, running `1440 / lapse` times as
    /// fast as real time from `now` by `lapseClock` seconds. Its offset from now is reduced by
    /// whole Metonic cycles (lapseCycle), never by the hour: no jump when t wraps.
    static func lapseDate(now: Date, lapse: Double, lapseClock: Double) -> Date {
        guard lapse > 0.05 else { return now }
        let rate = 1440.0 / lapse                                      // simulated s per real s
        var offset = (lapseClock * (rate - 1)).truncatingRemainder(dividingBy: lapseCycle)
        if offset < 0 { offset += lapseCycle }
        return now.addingTimeInterval(offset.isFinite ? offset : 0)
    }

    /// Meadow's Time of Day (Follow the Sun off): the sun and moon at local solar hour `hour` of a
    /// midsummer day at 40° N — sunrise ≈ 4:35, sunset ≈ 19:25 — with a waxing gibbous moon (up
    /// through the evening and into the night). Same packing as liveSky.
    static func fixedSky(hour: Double) -> (sun: simd_float4, moon: simd_float4, sky: simd_float4) {
        let d2r = Double.pi / 180
        let lat = 40 * d2r, decS = 23.0 * d2r, decM = -8.0 * d2r
        func wrapPi(_ x: Double) -> Double { let a = fmod(fmod(x + .pi, 2 * .pi) + 2 * .pi, 2 * .pi); return a - .pi }
        func halfArc(_ dec: Double, _ h0: Double) -> Double {
            acos(max(-1, min(1, (sin(h0) - sin(lat) * sin(dec)) / max(cos(lat) * cos(dec), 1e-9))))
        }
        func alt(_ H: Double, _ dec: Double) -> Double { asin(sin(lat) * sin(dec) + cos(lat) * cos(dec) * cos(H)) }
        let h = fmod(fmod(hour, 24) + 24, 24)
        let Hs = wrapPi((h - 12) * 15 * d2r)
        let elong = 2.3                                   // waxing gibbous: 132° east of the sun
        let Hm = wrapPi(Hs - elong)
        let raS = 90 * d2r                                // the June solstice sun
        return (simd_float4(Float(alt(Hs, decS)), Float(Hs), Float(halfArc(decS, -0.833 * d2r)), Float(lat)),
                simd_float4(Float(alt(Hm, decM)), Float(Hm), Float(halfArc(decM, 0.125 * d2r)), Float(elong)),
                simd_float4(Float(wrapPi(Hs + raS)), 1, 0, 0))
    }

    /// Low-precision sun and moon for `date` (NOAA / Meeus-style mean elements, ~0.01° sun,
    /// ~0.3° moon — sunrise/sunset good to a minute or two). Without a resolved location it
    /// assumes 40° N on the time zone's meridian, like astro().
    static func liveSky(at date: Date, location: (lat: Double, lon: Double)?)
        -> (sun: simd_float4, moon: simd_float4, sky: simd_float4) {
        let d2r = Double.pi / 180
        func wrapPi(_ x: Double) -> Double { let a = fmod(fmod(x + .pi, 2 * .pi) + 2 * .pi, 2 * .pi); return a - .pi }
        // Hour angle at which a body of declination `dec` crosses altitude h0 (0…π; π = never sets, 0 = never rises).
        func halfArc(_ lat: Double, _ dec: Double, _ h0: Double) -> Double {
            acos(max(-1, min(1, (sin(h0) - sin(lat) * sin(dec)) / max(cos(lat) * cos(dec), 1e-9))))
        }
        // Atmospheric refraction (Bennett), faded out below −1° so it stays continuous.
        func refracted(_ h: Double) -> Double {
            let hd = max(h / d2r, -1)
            let r = 1.02 / tan((hd + 10.3 / (hd + 5.11)) * d2r) / 60 * d2r
            return h + r * max(0, min(1, 1 + (h / d2r + 1) / 2))
        }
        let latDeg = location?.lat ?? 40
        let lonDeg = location?.lon ?? (Double(TimeZone.current.secondsFromGMT(for: date)) / 3600 * 15)
        let lat = latDeg * d2r
        let n = date.timeIntervalSince1970 / 86400 - 10957.5           // days since J2000.0
        let eps = (23.439 - 4e-7 * n) * d2r
        let lst = (280.46061837 + 360.98564736629 * n + lonDeg) * d2r

        // Sun: mean longitude + equation of centre → ecliptic longitude → RA/Dec.
        let L = (280.460 + 0.9856474 * n) * d2r, g = (357.528 + 0.9856003 * n) * d2r
        let lamS = L + (1.915 * sin(g) + 0.020 * sin(2 * g)) * d2r
        let raS = atan2(cos(eps) * sin(lamS), cos(lamS)), decS = asin(sin(eps) * sin(lamS))
        let Hs = wrapPi(lst - raS)
        let hs = asin(sin(lat) * sin(decS) + cos(lat) * cos(decS) * cos(Hs))

        // Moon: mean elements + the six largest periodic terms, topocentric parallax.
        let Lm = (218.316 + 13.176396 * n) * d2r, Mm = (134.963 + 13.064993 * n) * d2r
        let F = (93.272 + 13.229350 * n) * d2r, D = (297.850 + 12.190749 * n) * d2r
        let lamM = Lm + (6.289 * sin(Mm) + 1.274 * sin(2 * D - Mm) + 0.658 * sin(2 * D) + 0.214 * sin(2 * Mm)
                         - 0.186 * sin(g) - 0.114 * sin(2 * F)) * d2r
        let betM = (5.128 * sin(F) + 0.281 * sin(Mm + F) + 0.278 * sin(Mm - F) + 0.173 * sin(2 * D - F)) * d2r
        let dist = 385001 - 20905 * cos(Mm)                              // km
        let xm = cos(betM) * cos(lamM), ym = cos(betM) * sin(lamM), zm = sin(betM)
        let raM = atan2(ym * cos(eps) - zm * sin(eps), xm), decM = asin(ym * sin(eps) + zm * cos(eps))
        let Hm = wrapPi(lst - raM)
        var hm = asin(sin(lat) * sin(decM) + cos(lat) * cos(decM) * cos(Hm))
        hm -= asin(6378.0 / dist) * cos(hm)
        // Elongation from the sun, 0…2π (past π = waning).
        var elong = acos(max(-1, min(1, cos(betM) * cos(lamM - lamS))))
        if wrapPi(lamM - lamS) < 0 { elong = 2 * .pi - elong }

        return (simd_float4(Float(refracted(hs)), Float(Hs), Float(halfArc(lat, decS, -0.833 * d2r)), Float(lat)),
                simd_float4(Float(refracted(hm)), Float(Hm), Float(halfArc(lat, decM, 0.125 * d2r)), Float(elong)),
                simd_float4(Float(wrapPi(lst)), 1, 0, 0))
    }
}
