//  MusicSelfTest.swift — headless end-to-end test of music detection, with NO real player:
//  posts synthetic distributed notifications (fake payloads, on a private name prefix so
//  other apps listening to the real Spotify/Music names never see them), then checks what
//  renderers would read — music.json + cover + palette, through the real MusicFeed.
//
//  Run:  tools/music-selftest/run.sh <outDir>      (builds a CLI from Shared + App/Music + this
//        folder). Lives here, not in App/, so the shipping app doesn't contain it.
//
//  Apple Events are dry-run throughout (counted, never sent), and the "real gating" phase
//  asserts that nothing is even attempted while Spotify / Music aren't running.
//  Network: real lookups against open.spotify.com/oembed and itunes.apple.com.

import AppKit

@MainActor
enum MusicSelfTest {
    static func runAndExit(outDir: String) -> Never {
        exit(run(outDir: outDir))
    }

    // MARK: Harness state

    private static var passed = 0
    private static var failed: [String] = []
    static var out: URL!
    private static var stepIndex = 0
    static var prefix = ""
    static var feed: MusicFeed!
    static var storeDir: URL!

    static func say(_ s: String) { FileHandle.standardOutput.write(Data((s + "\n").utf8)) }

    static func check(_ ok: Bool, _ what: String) {
        if ok { passed += 1; say("  PASS  \(what)") } else { failed.append(what); say("  FAIL  \(what)") }
    }

    static func pump(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { RunLoop.main.run(mode: .default, before: min(end, Date().addingTimeInterval(0.02))) }
    }

    /// Sleeps in the run loop (no polling) so the CPU measurement sees only the monitor.
    private static func idle(_ seconds: TimeInterval) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            let t = Date()
            RunLoop.main.run(mode: .default, before: end)
            if Date().timeIntervalSince(t) < 0.001 { usleep(50_000) }   // no input sources: don't spin
        }
    }

    @discardableResult
    static func wait(_ timeout: TimeInterval, _ cond: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if cond() { return true }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02))
        }
        return cond()
    }

    /// Posted like the players do — WITHOUT the poster-side deliverImmediately override, so
    /// delivery to an inactive (suspended) app depends on the monitor's observer flag.
    private static func post(_ name: String, _ info: [String: Any]?) {
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name(prefix + name), object: nil, userInfo: info, deliverImmediately: false)
    }
    static func spotify(_ info: [String: Any]?) { post("com.spotify.client.PlaybackStateChanged", info) }
    static func music(_ info: [String: Any]?) { post("com.apple.Music.playerInfo", info) }

    /// Re-reads music.json through the contract reader.
    static var current: MusicState? { feed.poll(); return feed.state }

    static func near(_ a: Double?, _ b: Double, _ tol: Double) -> Bool { a.map { abs($0 - b) <= tol } ?? false }

    /// Saves music.json + the cover + a palette swatch sheet for review.
    private static func snapshot(_ name: String) {
        stepIndex += 1
        let base = out.appendingPathComponent("steps", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let tag = String(format: "%02d-%@", stepIndex, name)
        let json = storeDir.appendingPathComponent(MusicState.fileName)
        try? FileManager.default.copyItem(at: json, to: base.appendingPathComponent(tag + ".json"))
        feed.poll()
        if let s = feed.state, let art = s.artwork {
            try? FileManager.default.copyItem(at: feed.artDir.appendingPathComponent(art),
                                              to: base.appendingPathComponent(tag + "-art.jpg"))
            if let image = feed.artwork { writeSwatch(image, palette: s.palette ?? [], to: base.appendingPathComponent(tag + "-palette.png")) }
        }
    }

    private static func writeSwatch(_ art: CGImage, palette: [RGBA], to url: URL) {
        let side = 256, bar = 56
        guard let ctx = CGContext(data: nil, width: side, height: side + bar, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: MusicArtImage.srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.draw(art, in: CGRect(x: 0, y: bar, width: side, height: side))
        let w = palette.isEmpty ? side : side / palette.count
        for (i, c) in palette.enumerated() {
            ctx.setFillColor(CGColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1))
            ctx.fill(CGRect(x: i * w, y: 0, width: i == palette.count - 1 ? side - i * w : w, height: bar))
        }
        guard let img = ctx.makeImage(),
              let dst = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { return }
        CGImageDestinationAddImage(dst, img, nil)
        CGImageDestinationFinalize(dst)
    }

    private static func artFiles() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: feed.artDir.path)) ?? []).filter { $0.hasPrefix("art-") }.sorted()
    }

    private static func checkArtAndPalette(_ s: MusicState?, minPixels: Int, _ label: String) {
        check(s?.artwork != nil, "\(label): artwork named in music.json (\(s?.artwork ?? "nil"))")
        if let a = s?.artwork {
            check(FileManager.default.fileExists(atPath: feed.artDir.appendingPathComponent(a).path), "\(label): artwork file exists in music/")
        }
        let px = feed.artwork.map { max($0.width, $0.height) } ?? 0
        check(px >= minPixels, "\(label): artwork decodes via MusicFeed at \(px) px (≥ \(minPixels))")
        let p = s?.palette ?? []
        check((3...5).contains(p.count), "\(label): palette has \(p.count) colours (3–5)")
        let lum = p.map(MusicPalette.luminance)
        check(zip(lum, lum.dropFirst()).allSatisfy { $0 >= $1 - 1e-9 }, "\(label): palette brightest-first \(lum.map { String(format: "%.2f", $0) })")
        check(p.allSatisfy { (0...1).contains($0.r) && (0...1).contains($0.g) && (0...1).contains($0.b) && $0.a == 1 }, "\(label): palette values in 0…1 sRGB")
        if let image = feed.artwork {
            let missing = hueCoverage(image, p)
            check(missing.isEmpty, "\(label): every vivid hue covering ≥ 10 % of the cover is in the palette\(missing.isEmpty ? "" : " — missing " + missing.joined(separator: "; "))")
        }
    }

    /// Vivid hue families (Oklab chroma > 0.06, 30° bins) covering ≥ `minShare` of the cover
    /// must have a palette entry within 35° of hue and ≥ 60 % of their mean chroma — a palette
    /// of muddy averages (an azure sky blended with the greys beside it) fails this.
    static func hueCoverage(_ image: CGImage, _ palette: [RGBA], minShare: Double = 0.1) -> [String] {
        guard let px = MusicArtImage.rgba(image, side: 64) else { return ["no pixels"] }
        func hueChroma(_ r: Double, _ g: Double, _ b: Double) -> (h: Double, c: Double) {
            let lab = MusicPalette.oklab(r: r, g: g, b: b)
            var h = atan2(lab.b, lab.a) * 180 / .pi
            if h < 0 { h += 360 }
            return (h, (lab.a * lab.a + lab.b * lab.b).squareRoot())
        }
        var bins = [(n: Double, c: Double)](repeating: (0, 0), count: 12)
        var total = 0.0
        for k in stride(from: 0, to: px.count, by: 4) where px[k + 3] > 128 {
            total += 1
            let (h, c) = hueChroma(Double(px[k]) / 255, Double(px[k + 1]) / 255, Double(px[k + 2]) / 255)
            guard c > 0.06 else { continue }
            bins[Int(h / 30) % 12].n += 1
            bins[Int(h / 30) % 12].c += c
        }
        var missing: [String] = []
        for (i, b) in bins.enumerated() where total > 0 && b.n / total >= minShare {
            let hue = Double(i) * 30 + 15, want = b.c / b.n
            let ok = palette.contains { e in
                let (h, c) = hueChroma(e.r, e.g, e.b)
                return min(abs(h - hue), 360 - abs(h - hue)) <= 35 && c >= 0.6 * want
            }
            if !ok { missing.append(String(format: "hue %.0f° (%.0f %% of pixels, chroma %.3f)", hue, b.n / total * 100, want)) }
        }
        return missing
    }

    // MARK: Run

    static func run(outDir: String) -> Int32 {
        out = URL(fileURLWithPath: outDir, isDirectory: true)
        let fm = FileManager.default
        try? fm.removeItem(at: out)
        try? fm.createDirectory(at: out, withIntermediateDirectories: true)
        storeDir = out.appendingPathComponent("store", isDirectory: true)
        try? fm.createDirectory(at: storeDir, withIntermediateDirectories: true)
        setenv("DOTSTUDIO_STORE_DIR", storeDir.path, 1)
        unsetenv("DOTSTUDIO_MUSIC_FAKE")
        let store = SharedStore(role: .app)
        feed = MusicFeed(baseDir: store.baseDir)
        let realSpotifyRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").isEmpty
        let realMusicRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").isEmpty
        say("music self-test — store \(storeDir.path)")
        say("real players running: Spotify \(realSpotifyRunning), Music \(realMusicRunning) (never contacted: Apple Events are dry-run)")

        // ── Phase A: real gating (workspace detection), dry-run Apple Events, real network ──
        prefix = "com.davidlam.DotStudio.selftest.\(getpid()).a."
        var opts = MusicMonitor.Options()
        opts.appleEvents.dryRun = true
        opts.notificationPrefix = prefix
        opts.logging = true
        opts.logToStderr = ProcessInfo.processInfo.environment["DOTSTUDIO_MUSIC_MONITOR_LOG"] == "1"
        // Lyrics (LyricsSelfTest.swift): no network at all. MUSIC_SELFTEST_ONLY=lyrics runs just these.
        runLyrics(store: store)
        if ProcessInfo.processInfo.environment["MUSIC_SELFTEST_ONLY"] == "lyrics" { return finish() }
        let m = MusicMonitor(options: opts)

        say("\n[0] Payload parsing (unit)")
        let sp = MusicSpotifyAdapter(), am = MusicAppleMusicAdapter()
        check(MusicSpotifyAdapter.normalizedURI("https://open.spotify.com/intl-de/track/4cOdK2wGLETKBW3PvgPWqT?si=x") == "spotify:track:4cOdK2wGLETKBW3PvgPWqT",
              "Spotify web link → URI")
        let ad = sp.parse(["Track ID": "spotify:ad:000000012c603a6600000020316a17a1", "Name": "", "Player State": "Playing", "Duration": 30000])
        check(ad.isAd && ad.title == "Advertisement", "Spotify ad recognised (placeholder art, titled)")
        check(sp.parse(["Track ID": "spotify:local:Artist:Album:Song:215", "Name": "Song", "Player State": "Paused"]).isLocal, "Spotify local file recognised")
        check(MusicAppleMusicAdapter.persistentHex(NSNumber(value: Int64(-1))) == "FFFFFFFFFFFFFFFF", "negative PersistentID → unsigned hex")
        check(MusicAppleMusicAdapter.persistentHex("a1b2c3d4e5f60718") == "A1B2C3D4E5F60718", "hex PersistentID string normalised")
        let ids = MusicAppleMusicAdapter.storeIDs("https://music.apple.com/ca/album/whenever/1612648318?i=1612648319")
        check(ids.track == "1612648319" && ids.album == "1612648318", "music.apple.com Store URL → track + album ids")
        let p = am.parse(["Persistent ID": "1A2B", "Name": "X", "Player State": "Stopped", "Total Time": "180000"])
        check(p.state == .stopped && p.trackID == "music:1A2B" && p.duration == 180, "'Persistent ID' spelling + numeric string Total Time")
        check(am.parse(nil).state == nil && !am.parse(nil).hasTrackFields, "nil userInfo → empty report")
        check(MusicArtworkResolver.largeAppleImage("https://is1-ssl.mzstatic.com/image/thumb/a/b.jpg/100x100bb.jpg").hasSuffix("/1200x1200bb.jpg"),
              "artworkUrl100 → 1200x1200bb")
        check(MusicArtworkResolver.largeSpotifyImage("https://i.scdn.co/image/ab67616d00001e02abc") == "https://i.scdn.co/image/ab67616d0000b273abc",
              "Spotify 300 px id → 640 px id")


        say("\n[0b] Review fixes (unit): permission event, Apple Events read gate, heartbeat, overlay refresh")
        check(MusicAppleEvents.requestEventClass == AEEventClass(0x636F_7265) && MusicAppleEvents.requestEventID == AEEventID(0x6765_7464)
              && MusicAppleEvents.requestEventClass != AEEventClass(typeWildCard),
              "the permission PROMPT is requested for a concrete event ('core'/'getd'), not typeWildCard")
        var aeRead = MusicReport(source: .spotify, origin: .appleEvents)
        aeRead.state = .playing; aeRead.hasTrackFields = true; aeRead.position = 0
        check(MusicReport.acceptingAppleEventsRead(aeRead, errorCode: -1712) == nil, "an Apple Events read with a failed event (-1712 timeout) is dropped whole")
        check(MusicReport.acceptingAppleEventsRead(nil, errorCode: 0) == nil
              && MusicReport.acceptingAppleEventsRead(MusicReport(source: .spotify, origin: .appleEvents), errorCode: 0) == nil,
              "…as is one without a recognisable play state")
        let stripped = MusicReport.acceptingAppleEventsRead(aeRead, errorCode: 0)
        check(stripped?.state == .playing && stripped?.hasTrackFields == false, "track fields that all came back nil are not track fields (no 'empty track' clear)")
        var farRead = aeRead; farRead.title = "T"; farRead.duration = 100; farRead.position = 500
        check(MusicReport.acceptingAppleEventsRead(farRead, errorCode: 0)?.position == nil, "a position far past the duration is dropped")

        let nowT = Date().timeIntervalSince1970
        var stream = MusicState(); stream.title = "Radio"; stream.isPlaying = true; stream.position = 0; stream.positionAt = nowT - 3600
        stream.updatedAt = nowT
        check(stream.isVisible(at: Date().addingTimeInterval(864_000), lingerMinutes: 5),
              "a 1.3 writer's stream (no heartbeat field) still never goes stale (back-compatible)")
        stream.heartbeat = 180
        check(stream.isVisible(at: Date().addingTimeInterval(200), lingerMinutes: 5), "heartbeat 180 s: a stream 200 s after its last write is visible")
        check(!stream.isVisible(at: Date().addingTimeInterval(400), lingerMinutes: 5), "…and stale ~2 heartbeats later (crash / force quit left it 'playing')")
        var timed = stream; timed.duration = 3000; timed.positionAt = nowT
        check(timed.isVisible(at: Date().addingTimeInterval(1200), lingerMinutes: 5), "the heartbeat rule leaves tracks with a duration alone")
        let oldJSON = #"{"title":"Old","isPlaying":true,"updatedAt":1}"#
        let decodedOld = try? JSONDecoder().decode(MusicState.self, from: Data(oldJSON.utf8))
        check(decodedOld?.heartbeat == nil && decodedOld?.title == "Old", "music.json without 'heartbeat' decodes (add-only field)")
        let roundTrip = (try? JSONEncoder().encode(stream)).flatMap { try? JSONDecoder().decode(MusicState.self, from: $0) }
        check(roundTrip?.heartbeat == 180, "heartbeat round-trips through music.json")

        // Overlay: same track id, new words (a stream's next song) must redraw — offscreen render.
        let overlay = MusicOverlayLayer()
        overlay.frame = CGRect(x: 0, y: 0, width: 1280, height: 800)
        overlay.contentsScale = 1
        overlay.reduceMotion = true
        overlay.ambientMotion = false
        var ost = MusicState(); ost.title = "First Song"; ost.artist = "Radio One"; ost.trackID = "music:00000000000000AA"
        ost.isPlaying = true; ost.position = 0; ost.positionAt = Date().timeIntervalSince1970
        func renderOverlay() -> Data? {
            guard let ctx = CGContext(data: nil, width: 1280, height: 800, bitsPerComponent: 8, bytesPerRow: 1280 * 4,
                                      space: MusicArtImage.srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            overlay.render(in: ctx)
            return ctx.data.map { Data(bytes: $0, count: 1280 * 800 * 4) }
        }
        overlay.update(mode: .card(.bottomLeft), music: MusicSnapshot(state: ost, artwork: nil, revision: 1), settings: MusicSpec(), animated: false)
        let textBefore = overlay.debugRects.filter { $0.kind == "text" }.map(\.rect)
        let pixelsBefore = renderOverlay()
        ost.title = "A Much Longer Second Song Title"; ost.artist = "Radio One Late Night"
        overlay.update(mode: .card(.bottomLeft), music: MusicSnapshot(state: ost, artwork: nil, revision: 2), settings: MusicSpec(), animated: false)
        let textAfter = overlay.debugRects.filter { $0.kind == "text" }.map(\.rect)
        let pixelsAfter = renderOverlay()
        check(!textBefore.isEmpty && textBefore != textAfter, "overlay: new title/artist under the same track id re-lays the text (\(textBefore.count) → \(textAfter.count) blocks)")
        check(pixelsBefore != nil && pixelsBefore != pixelsAfter, "overlay: …and the offscreen render changes")
        ost.album = "Late Album"
        overlay.update(mode: .card(.bottomLeft), music: MusicSnapshot(state: ost, artwork: nil, revision: 3), settings: MusicSpec(), animated: false)
        let textAlbum = overlay.debugRects.filter { $0.kind == "text" }.map(\.rect)
        ost.duration = 200
        overlay.update(mode: .card(.bottomLeft), music: MusicSnapshot(state: ost, artwork: nil, revision: 4), settings: MusicSpec(), animated: false)
        let pixelsDuration = renderOverlay()
        check(textAlbum != textAfter || pixelsDuration != pixelsAfter, "overlay: a late album / duration refreshes too")

        say("\n[0c] Artwork resolver: bounded bookkeeping, Apple Events timeout, session released")
        let pruneRes = MusicArtworkResolver(cacheDir: out.appendingPathComponent("cache-prune", isDirectory: true)) { _ in nil }
        let pruneOK: Bool = awaitValue {
            await pruneRes.noteMiss("old", at: Date().addingTimeInterval(-3600))
            await pruneRes.noteMiss("new")
            return await pruneRes.missCount == 1
        } ?? false
        check(pruneOK, "misses older than 30 min are pruned when another is recorded")
        let invalidated: Bool = awaitValue { await pruneRes.invalidate(); return await pruneRes.isInvalidated } ?? false
        check(invalidated, "invalidate() releases the resolver's URLSession")
        var hangCfg = MusicArtworkResolver.Config()
        hangCfg.simulateOffline = true
        hangCfg.appleEventsTimeout = 1.0
        hangCfg.debounce = 0.05
        let hangRes = MusicArtworkResolver(cacheDir: out.appendingPathComponent("cache-hang", isDirectory: true), config: hangCfg) { _ in
            try? await Task.sleep(nanoseconds: 30_000_000_000)   // a stuck Apple Events queue
            return nil
        }
        var hreq = MusicArtRequest(source: .spotify, trackKey: "spotify|spotify:track:FAKEFAKEFAKEFAKEFAKEHG")
        hreq.trackID = "spotify:track:FAKEFAKEFAKEFAKEFAKEHG"; hreq.useAppleEvents = true; hreq.pid = getpid()
        let th = Date()
        let hung = awaitOutcome(hangRes, hreq)
        let hungSecs = Date().timeIntervalSince(th)
        let hangStats: MusicArtStats? = awaitValue { await hangRes.currentStats() }
        check(hung?.isFailure == true && hungSecs < 4 && hangStats?.appleEventTimeouts == 1,
              "a stuck Apple Events art read is abandoned after its timeout and the public lookup still runs (\(String(format: "%.1f", hungSecs)) s)")
        // #9: a player skipped while paused answers the art read with the PREVIOUS track's cover.
        // It must not become (and be cached as) the new track's cover.
        var staleCfg = MusicArtworkResolver.Config()
        staleCfg.networkEnabled = false
        let coverBytes: Data = {
            let ctx = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(red: 0.8, green: 0.3, blue: 0.2, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
            ctx.setFillColor(red: 0.1, green: 0.5, blue: 0.9, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
            let d = NSMutableData()
            let dst = CGImageDestinationCreateWithData(d, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(dst, ctx.makeImage()!, nil); CGImageDestinationFinalize(dst)
            return d as Data
        }()
        let staleRes = MusicArtworkResolver(cacheDir: out.appendingPathComponent("cache-stale", isDirectory: true), config: staleCfg) { _ in
            .data(coverBytes)                                   // whatever is asked: the same cover
        }
        func aeReq(_ id: String, album: String) -> MusicArtRequest {
            var r = MusicArtRequest(source: .music, trackKey: "music|music:\(id)")
            r.trackID = "music:\(id)"; r.title = "Track \(id)"; r.artist = "Fixture"; r.album = album
            r.useAppleEvents = true; r.pid = getpid()
            return r
        }
        let first = awaitOutcome(staleRes, aeReq("A1", album: "First Album"))
        let skipped = awaitOutcome(staleRes, aeReq("B1", album: "Other Album"))
        let sameAlbum = awaitOutcome(staleRes, aeReq("A2", album: "First Album"))
        let staleStats: MusicArtStats? = awaitValue { await staleRes.currentStats() }
        check(first?.result?.origin == "appleEvents", "Apple Events art for a track is used (\(first?.result?.origin ?? "none"))")
        check(skipped?.result == nil && staleStats?.appleEventStale == 1,
              "the same cover again for a track from ANOTHER album is the previous track's — not used, not cached (\(skipped?.result?.origin ?? "none"))")
        check(sameAlbum?.result?.origin == "appleEvents", "…the same cover for the next track of the SAME album is used")
        // The previous cover usually came from the DISK CACHE (a new resolver per start): what
        // was shown is remembered whatever its source, so A's cover for B is still caught.
        func cover(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> Data {
            let ctx = CGContext(data: nil, width: 96, height: 96, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.setFillColor(red: r, green: g, blue: b, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 96, height: 96))
            ctx.setFillColor(red: 1 - r, green: 1 - g, blue: 1 - b, alpha: 1); ctx.fill(CGRect(x: 24, y: 24, width: 48, height: 30))
            let d = NSMutableData()
            let dst = CGImageDestinationCreateWithData(d, "public.png" as CFString, 1, nil)!
            CGImageDestinationAddImage(dst, ctx.makeImage()!, nil); CGImageDestinationFinalize(dst)
            return d as Data
        }
        let coverA = cover(0.9, 0.2, 0.3), coverB = cover(0.1, 0.6, 0.2)
        let cacheDirA = out.appendingPathComponent("cache-shown", isDirectory: true)
        try? FileManager.default.removeItem(at: cacheDirA)
        final class Answer: @unchecked Sendable { var data: Data = Data() }
        let answer = Answer()
        let seed = MusicArtworkResolver(cacheDir: cacheDirA, config: staleCfg) { _ in .data(answer.data) }
        func noAlbum(_ id: String, paused: Bool) -> MusicArtRequest {
            var r = MusicArtRequest(source: .music, trackKey: "music|music:\(id)")
            r.trackID = "music:\(id)"; r.title = "Track \(id)"
            r.useAppleEvents = true; r.pid = getpid(); r.paused = paused
            return r
        }
        answer.data = coverA
        let seeded = awaitOutcome(seed, noAlbum("CA", paused: false))
        let fresh = MusicArtworkResolver(cacheDir: cacheDirA, config: staleCfg) { _ in .data(answer.data) }
        let fromCache = awaitOutcome(fresh, noAlbum("CA", paused: false))
        let lagged = awaitOutcome(fresh, noAlbum("CB", paused: true))            // still A's cover
        answer.data = coverB
        let caughtUp = awaitOutcome(fresh, noAlbum("CB", paused: true))          // B's own cover now
        let shownStats: MusicArtStats? = awaitValue { await fresh.currentStats() }
        check(seeded?.result?.origin == "appleEvents" && fromCache?.result?.origin == "cache",
              "a cover cached earlier comes back from the cache (\(fromCache?.result?.origin ?? "none"))")
        check(lagged?.result == nil && shownStats?.appleEventStale == 1,
              "skipped while paused, the player's answer is the CACHED previous cover — caught, not cached for the new track (\(lagged?.result?.origin ?? "none"))")
        check(caughtUp?.result?.origin == "appleEvents",
              "…and once the player catches up, the new track's own cover is used (\(caughtUp?.result?.origin ?? "none"))")
        // Internet radio / a station logo / no album metadata: the same art for every track while
        // PLAYING is right — every track keeps it (only a paused skip is suspect).
        answer.data = coverA
        let radio = MusicArtworkResolver(cacheDir: out.appendingPathComponent("cache-radio-\(UUID().uuidString)", isDirectory: true),
                                         config: staleCfg) { _ in .data(answer.data) }
        let logos = ["R1", "R2", "R3", "R4"].map { awaitOutcome(radio, noAlbum($0, paused: false))?.result?.origin ?? "none" }
        let pausedSkip = awaitOutcome(radio, noAlbum("R5", paused: true))
        let afterPause = awaitOutcome(radio, noAlbum("R6", paused: false))
        let radioStats: MusicArtStats? = awaitValue { await radio.currentStats() }
        check(logos.allSatisfy { $0 == "appleEvents" },
              "a station's logo for every track (no album) while playing is used each time (\(logos.joined(separator: ", ")))")
        check(pausedSkip?.result == nil && afterPause?.result?.origin == "appleEvents" && radioStats?.appleEventStale == 1,
              "…a paused skip with the same logo is held back once, and the next playing track has it again")

        say("\n[start]")
        check(m.start(store: store), "start(store:) monitors with default settings (card on by default)")
        check(m.isMonitoring, "isMonitoring")
        m.flushWrites()
        check(wait(2) { current != nil && current?.hasTrack == false }, "start clears music.json (empty state written)")

        say("\n[1] Spotify track — payload + real oEmbed lookup")
        let t0 = Date().timeIntervalSince1970
        spotify(["Name": "Never Gonna Give You Up", "Artist": "Rick Astley", "Album": "Whenever You Need Somebody",
                 "Duration": 213_573, "Track ID": "spotify:track:4cOdK2wGLETKBW3PvgPWqT",
                 "Playback Position": 12.5, "Player State": "Playing", "Disc Number": 1, "Popularity": 77])
        check(wait(15) { current?.artwork != nil && current?.title == "Never Gonna Give You Up" }, "music.json shows the Spotify track with artwork")
        var s = current
        check(s?.source == .spotify, "source = spotify")
        check(s?.artist == "Rick Astley" && s?.album == "Whenever You Need Somebody", "artist / album")
        check(near(s?.duration, 213.573, 0.001), "duration 213.573 s (from ms)")
        check(s?.isPlaying == true && s?.pausedAt == nil, "isPlaying, no pausedAt")
        check(near(s?.position, 12.5, 0.01) && near(s?.positionAt, t0, 2), "position 12.5 s measured at notification time")
        check(s?.positionIsApproximate == false, "Spotify position is exact")
        check(near(s.map { $0.elapsed() }, 12.5 + (Date().timeIntervalSince1970 - t0), 1.0), "elapsed() extrapolates while playing")
        check(s?.trackID == "spotify:track:4cOdK2wGLETKBW3PvgPWqT", "trackID = Spotify URI")
        check(s?.isPodcast == false, "not a podcast")
        check(s?.isVisible(lingerMinutes: 5) == true, "visible to renderers")
        checkArtAndPalette(s, minPixels: 600, "spotify")
        check(m.state == s.map { var x = $0; x.updatedAt = nil; return x }, "@Published state mirrors music.json")
        check(m.artwork != nil, "@Published artwork image for in-app UI")
        check(m.activeSource == .spotify && m.spotify.isPlaying && m.spotify.hasTrack, "player status: Spotify playing")
        snapshot("spotify-playing")

        say("\n[2] Spotify pause → linger fields")
        let tp = Date().timeIntervalSince1970
        spotify(["Name": "Never Gonna Give You Up", "Artist": "Rick Astley", "Album": "Whenever You Need Somebody",
                 "Duration": 213_573, "Track ID": "spotify:track:4cOdK2wGLETKBW3PvgPWqT",
                 "Playback Position": 20.0, "Player State": "Paused"])
        check(wait(3) { current?.isPlaying == false }, "isPlaying false after Paused")
        s = current
        check(near(s?.pausedAt, tp, 2), "pausedAt ≈ now")
        check(near(s?.position, 20.0, 0.01) && near(s.map { $0.elapsed() }, 20.0, 0.01), "position frozen at 20 s")
        let pausedAt = s?.pausedAt ?? 0
        check(s?.isVisible(at: Date(timeIntervalSince1970: pausedAt + 4.9 * 60), lingerMinutes: 5) == true, "still visible 4.9 min after pause")
        check(s?.isVisible(at: Date(timeIntervalSince1970: pausedAt + 5.1 * 60), lingerMinutes: 5) == false, "hidden 5.1 min after pause (5-min linger)")
        check(s?.artwork != nil, "artwork kept while paused")
        // A repeat Paused report must not extend the linger.
        pump(1.1)
        spotify(["Name": "Never Gonna Give You Up", "Track ID": "spotify:track:4cOdK2wGLETKBW3PvgPWqT", "Playback Position": 20.0, "Player State": "Paused"])
        pump(0.5)
        check(current?.pausedAt == pausedAt, "repeated Paused keeps the original pausedAt")
        snapshot("spotify-paused")

        say("\n[2b] Skip while paused (#9): the new track's cover replaces the old one, not just the title")
        let pausedArt = current?.artwork
        let pausedImage = feed.artwork
        spotify(["Name": "Mr. Brightside", "Artist": "The Killers", "Album": "Hot Fuss", "Duration": 222_973,
                 "Track ID": "spotify:track:3n3Ppam7vgaVa1iaRUc9Lp", "Playback Position": 0.0, "Player State": "Paused"])
        check(wait(15) { current?.title == "Mr. Brightside" && current?.artwork != nil && current?.artwork != pausedArt },
              "music.json: the new track, still paused, with ITS cover (\(current?.artwork ?? "none") — was \(pausedArt ?? "none"))")
        s = current
        check(s?.isPlaying == false && s?.pausedAt != nil, "…still paused (the linger runs from the skip)")
        check(feed.artwork != nil && feed.artwork !== pausedImage, "…and readers decode the new cover (MusicFeed artwork replaced)")
        check(m.artwork != nil && s?.isVisible(lingerMinutes: 5) == true, "…in-app artwork published, visible to renderers")
        // Back to the first track (paused) for the steps after this one.
        spotify(["Name": "Never Gonna Give You Up", "Artist": "Rick Astley", "Album": "Whenever You Need Somebody",
                 "Duration": 213_573, "Track ID": "spotify:track:4cOdK2wGLETKBW3PvgPWqT",
                 "Playback Position": 20.0, "Player State": "Paused"])
        check(wait(15) { current?.title == "Never Gonna Give You Up" && current?.artwork == pausedArt },
              "skip back while paused: the first cover returns (from the cache)")
        snapshot("spotify-paused-skip")

        say("\n[3] Spotify Stopped → clear")
        spotify(["Player State": "Stopped"])
        check(wait(3) { current?.hasTrack == false }, "Stopped clears the track")
        s = current
        check(s?.artwork == nil && s?.title == nil && feed.isVisible(settings: MusicSpec()) == false, "nothing visible, no artwork")
        check(m.activeSource == nil && m.spotify.hasTrack == false, "no active source")
        check(artFiles().count <= 1, "old covers pruned (\(artFiles().count) left, previous kept briefly)")
        snapshot("spotify-stopped")

        say("\n[4] Apple Music catalog track — Store URL → real iTunes lookup")
        let persistent: Int64 = -5_123_456_789_012_345_678
        let tm = Date().timeIntervalSince1970
        music(["Name": "Never Gonna Give You Up (2022 Remaster)", "Artist": "Rick Astley",
               "Album": "Whenever You Need Somebody (Deluxe Edition - 2022 Remaster)", "Total Time": 213_000,
               "Player State": "Playing", "PersistentID": NSNumber(value: persistent),
               "Store URL": "itms://itunes.com/album?p=1612648318&i=1612648319", "Genre": "Pop", "Rating": 0])
        check(wait(15) { current?.artwork != nil && current?.source == .music }, "music.json shows the Music track with artwork")
        s = current
        let hex = String(format: "%016llX", UInt64(bitPattern: persistent))
        check(s?.trackID == "music:" + hex, "trackID = music:<hex persistent id> (\(s?.trackID ?? "nil"))")
        check(s?.positionIsApproximate == true, "no Automation ⇒ position approximate")
        check(near(s?.position, 0, 0.01) && near(s?.positionAt, tm, 2), "position counted from 0 at track start")
        check(near(s?.duration, 213, 0.01), "duration from Total Time (ms)")
        checkArtAndPalette(s, minPixels: 1000, "music catalog")
        let writesBefore = m.writer?.writeCount ?? 0
        pump(2.0)
        check(near(current.map { $0.elapsed() }, Date().timeIntervalSince1970 - tm, 1.0), "approximate position advances by extrapolation")
        check((m.writer?.writeCount ?? 0) == writesBefore, "idle playback writes nothing (readers extrapolate)")
        snapshot("music-catalog")

        say("\n[5] Apple Music local file — search fallback")
        music(["Name": "Wonderwall", "Artist": "Oasis", "Album": "(What's the Story) Morning Glory?", "Total Time": 258_000,
               "Player State": "Playing", "PersistentID": NSNumber(value: Int64(0x1234_5678_9ABC_DEF0)),
               "Location": "file:///Users/test/Music/Oasis/Wonderwall.m4a"])
        check(wait(15) { current?.title == "Wonderwall" && current?.artwork != nil }, "local file gets artwork from iTunes search")
        s = current
        check(s?.trackID == "music:123456789ABCDEF0", "local file trackID")
        checkArtAndPalette(s, minPixels: 1000, "music local")
        snapshot("music-local")

        say("\n[6] Apple Music pause → resume (approximate position freezes, then continues)")
        pump(1.0)
        music(["Name": "Wonderwall", "Artist": "Oasis", "Album": "(What's the Story) Morning Glory?", "Total Time": 258_000,
               "Player State": "Paused", "PersistentID": NSNumber(value: Int64(0x1234_5678_9ABC_DEF0))])
        check(wait(3) { current?.isPlaying == false }, "Music paused")
        s = current
        let frozen = s?.position ?? -1
        check(frozen > 0.5 && near(s?.pausedAt, Date().timeIntervalSince1970, 2), "position frozen at \(String(format: "%.2f", frozen)) s, pausedAt set")
        pump(1.5)
        check(near(current.map { $0.elapsed() }, frozen, 0.001), "elapsed doesn't move while paused")
        music(["Name": "Wonderwall", "Artist": "Oasis", "Album": "(What's the Story) Morning Glory?", "Total Time": 258_000,
               "Player State": "Playing", "PersistentID": NSNumber(value: Int64(0x1234_5678_9ABC_DEF0))])
        check(wait(3) { current?.isPlaying == true }, "Music resumed")
        s = current
        check(s?.pausedAt == nil && near(s?.position, frozen, 0.01), "resume keeps the frozen position, clears pausedAt")
        snapshot("music-resumed")

        say("\n[7] Podcasts")
        spotify(["Name": "Episode 12: Long Talk", "Artist": "Some Show", "Album": "Some Show", "Duration": 3_600_000,
                 "Track ID": "spotify:episode:0000000000000000000001", "Playback Position": 600.0, "Player State": "Playing"])
        check(wait(8) { current?.source == .spotify && current?.title == "Episode 12: Long Talk" }, "auto source follows the player that most recently started (Spotify)")
        s = current
        check(s?.isPodcast == true, "Spotify episode ⇒ isPodcast")
        check(wait(8) { m.state.title == "Episode 12: Long Talk" && current?.artwork == nil && m.artwork == nil }, "unknown episode ⇒ placeholder art (artwork nil)")
        music(["Name": "Long Mix", "Artist": "DJ", "Album": "Mixes", "Total Time": 1_800_000, "Player State": "Playing",
               "PersistentID": NSNumber(value: Int64(42))])
        check(wait(8) { current?.title == "Long Mix" }, "Music long track becomes active")
        check(current?.isPodcast == true, "duration > 15 min ⇒ isPodcast (heuristic)")
        snapshot("podcast")

        say("\n[8] Rapid skips — debounce + rate limit")
        let statsBefore = awaitStats(m)
        let writes0 = m.writer?.writeCount ?? 0
        spotify(["Player State": "Stopped"])
        music(["Player State": "Stopped"])
        wait(3) { current?.hasTrack == false }
        let writes1 = m.writer?.writeCount ?? 0
        for i in 0..<8 {
            spotify(["Name": "Skip \(i)", "Artist": "Nobody", "Album": "Skips", "Duration": 200_000,
                     "Track ID": String(format: "spotify:track:FAKEFAKEFAKEFAKEFAKE%02d", i), "Playback Position": 0.0, "Player State": "Playing"])
            pump(0.12)
        }
        spotify(["Name": "Mr. Brightside", "Artist": "The Killers", "Album": "Hot Fuss", "Duration": 222_973,
                 "Track ID": "spotify:track:3n3Ppam7vgaVa1iaRUc9Lp", "Playback Position": 0.0, "Player State": "Playing"])
        check(wait(15) { current?.title == "Mr. Brightside" && current?.artwork != nil }, "settles on the last track with its artwork")
        pump(1.0)
        let statsAfter = awaitStats(m)
        let oembeds = (statsAfter?.spotifyRequestTotal ?? 0) - (statsBefore?.spotifyRequestTotal ?? 0)
        let skipWrites = (m.writer?.writeCount ?? 0) - writes1
        check(oembeds <= 2, "9 tracks in ~1 s → \(oembeds) oEmbed request(s) (debounced; only the settled track)")
        check(skipWrites <= 4, "9 tracks in ~1 s → \(skipWrites) music.json writes (coalesced)")
        _ = writes0
        snapshot("rapid-skips")

        // Apple: rapid Music skips with store ids — only the settled one is looked up.
        let appleBefore = statsAfter?.appleRequestTotal ?? 0
        for i in 0..<6 {
            music(["Name": "Store Skip \(i)", "Artist": "Rick Astley", "Album": "Whenever You Need Somebody (Deluxe Edition - 2022 Remaster)",
                   "Total Time": 200_000, "Player State": "Playing", "PersistentID": NSNumber(value: Int64(1000 + i)),
                   "Store URL": "itms://itunes.com/album?p=1612648318&i=\(1612648319 + i)"])
            pump(0.1)
        }
        check(wait(15) { current?.title == "Store Skip 5" && m.state.artwork != nil }, "Music rapid skips settle with artwork")
        let appleStats = awaitStats(m)
        let appleDelta = (appleStats?.appleRequestTotal ?? 0) - appleBefore
        check(appleDelta <= 2, "6 Music skips → \(appleDelta) iTunes request(s)")
        let times = (appleStats?.appleRequests ?? []).map(\.timeIntervalSince1970).sorted()
        let maxPerMinute = times.indices.map { i in times[i...].prefix { $0 - times[i] < 60 }.count }.max() ?? 0
        check(maxPerMinute <= 20, "iTunes requests in any 60 s window: \(maxPerMinute) (≤ 20)")
        let pruned: MusicArtStats? = awaitValue { await m.resolver?.prune(now: Date().addingTimeInterval(61)); return await m.resolver?.currentStats() } ?? nil
        check(pruned.map { $0.appleRequests.isEmpty && $0.spotifyRequests.isEmpty } == true
              && pruned?.appleRequestTotal == appleStats?.appleRequestTotal && (pruned?.spotifyRequestTotal ?? 0) > 0,
              "request-time stats keep only the last 60 s (all aged out a minute later; totals kept: \(pruned?.appleRequestTotal ?? 0) Apple / \(pruned?.spotifyRequestTotal ?? 0) Spotify)")

        say("\n[9] Rate limiter (unit)")
        var limiter = MusicRateLimiter(limit: 20, per: 60)
        let base = Date(timeIntervalSince1970: 1_000_000)
        let first20 = (0..<20).map { limiter.reserve(now: base.addingTimeInterval(Double($0) * 0.1)) }
        check(first20.allSatisfy { $0 == 0 }, "first 20 requests go immediately")
        let w21 = limiter.reserve(now: base.addingTimeInterval(2))
        check(abs(w21 - 58) < 0.01, "21st waits until the first leaves the window (\(String(format: "%.1f", w21)) s)")
        let w22 = limiter.reserve(now: base.addingTimeInterval(2))
        check(abs(w22 - 58.1) < 0.01, "22nd queues behind it (\(String(format: "%.1f", w22)) s)")
        check(limiter.reserve(now: base.addingTimeInterval(200)) == 0, "free again after the window")

        say("\n[10] Unknown / garbage payloads")
        spotify(nil)
        spotify(["Player State": 42])
        spotify(["Name": 42, "Artist": ["x"], "Duration": "abc", "Player State": "Banana", "Track ID": 7])
        spotify(["Duration": true, "Playback Position": -5, "Player State": "Playing"])
        music(["Total Time": "soon", "PersistentID": "zzz", "Store URL": "::not a url::"])
        pump(1.0)
        check(m.isMonitoring && current?.title == "Store Skip 5", "garbage ignored; current track unchanged")
        spotify(["Name": "", "Artist": "", "Player State": "Playing"])
        music(["Name": "", "Player State": "Playing"])
        check(wait(3) { current?.hasTrack == false }, "empty track ⇒ nothing playing")
        music(["Name": "Odd", "Artist": "X", "Total Time": -5, "Store URL": "::not a url::", "PersistentID": "zzz", "Player State": "Fast Forwarding"])
        check(wait(8) { current?.title == "Odd" && current?.isPlaying == true }, "odd-but-valid payload accepted (Fast Forwarding = playing)")
        check(current?.duration == nil, "negative duration dropped")
        music(["Player State": "Stopped"])
        check(wait(3) { current?.hasTrack == false }, "Stopped clears")
        snapshot("garbage")

        say("\n[11] Source preference")
        spotify(["Name": "Mr. Brightside", "Artist": "The Killers", "Album": "Hot Fuss", "Duration": 222_973,
                 "Track ID": "spotify:track:3n3Ppam7vgaVa1iaRUc9Lp", "Playback Position": 5.0, "Player State": "Playing"])
        pump(0.3)
        music(["Name": "Wonderwall", "Artist": "Oasis", "Album": "(What's the Story) Morning Glory?", "Total Time": 258_000,
               "Player State": "Paused", "PersistentID": NSNumber(value: Int64(0x1234_5678_9ABC_DEF0))])
        check(wait(5) { current?.title == "Mr. Brightside" }, "auto: playing Spotify beats paused Music")
        var pinned = MusicSpec(); pinned.source = .music
        m.apply(settings: pinned)
        check(wait(5) { current?.title == "Wonderwall" && current?.source == .music }, "pinned to Apple Music ⇒ Music's (paused) track")
        check(wait(5) { current?.artwork != nil }, "pinned track's cover comes from the disk cache")
        m.apply(settings: MusicSpec())
        check(wait(5) { current?.title == "Mr. Brightside" }, "back to automatic")

        say("\n[11b] Inactive app: AppKit suspends distributed delivery — .deliverImmediately still gets through")
        let dnc = DistributedNotificationCenter.default()
        var controlHits = 0
        let control = MusicNotificationReceiver { _, _ in controlHits += 1 }   // negative control
        dnc.addObserver(control, selector: #selector(MusicNotificationReceiver.received(_:)),
                        name: Notification.Name(prefix + "com.spotify.client.PlaybackStateChanged"), object: nil,
                        suspensionBehavior: .drop)
        dnc.suspended = true
        spotify(["Name": "While Suspended", "Artist": "Nobody", "Album": "Tests", "Duration": 200_000,
                 "Track ID": "spotify:track:FAKEFAKEFAKEFAKEFAKE11", "Playback Position": 1.0, "Player State": "Playing"])
        check(wait(5) { current?.title == "While Suspended" }, "monitor's .deliverImmediately observer received it while suspended")
        pump(0.5)
        check(controlHits == 0, "a .drop observer on the same name did NOT (suspension was real)")
        dnc.suspended = false
        pump(0.3)
        spotify(["Name": "While Suspended", "Track ID": "spotify:track:FAKEFAKEFAKEFAKEFAKE11", "Playback Position": 2.0, "Player State": "Playing"])
        check(wait(3) { controlHits == 1 }, "…and the control does receive once resumed (\(controlHits))")
        dnc.suspended = false
        dnc.removeObserver(control)

        say("\n[12] Apple Events gating (real workspace detection)")
        if realSpotifyRunning || realMusicRunning {
            // These three describe players that AREN'T running; with a real one open on this Mac
            // (the owner listening while the test runs) they can't hold, so they're skipped too.
            say("  SKIP  a real player is running — dry-run counted \(m.appleEvents.totalAttempts) would-be events, none sent")
            say("  SKIP  automation status / control refusal while not running (a real player is running)")
        } else {
            check(m.appleEvents.totalAttempts == 0, "players not running ⇒ 0 Apple Events attempted (incl. permission checks)")
            check(m.spotify.automation == .unknown && m.music.automation == .unknown, "automation status unknown while not running (never prompted)")
            check(m.playPause() == false && m.next() == false, "controls refuse when the player isn't running (never launch)")
        }

        say("\n[13] stop() clears")
        m.stop()
        check(current?.hasTrack == false && !m.isMonitoring, "stop() writes an empty state")
        pump(0.3)
        spotify(["Name": "After Stop", "Track ID": "spotify:track:FAKEFAKEFAKEFAKEFAKEZZ", "Player State": "Playing"])
        pump(0.5)
        check(current?.hasTrack == false, "no observers after stop()")
        var off = MusicSpec(); off.setDisplay(.off)
        check(m.start(store: store, settings: off) == false && !m.isMonitoring, "start() is a no-op when nothing needs monitoring")
        // "Also on the live wallpaper" only adds a place to show music: with Show music off it
        // shows nothing, so it must not keep the watcher (or the Automation prompt) alive.
        var wallOnly = MusicSpec(); wallOnly.setDisplay(.off); wallOnly.cardOnWallpaper = true
        check(!wallOnly.needsMonitoring && !wallOnly.drawsOnWallpaper
              && m.start(store: store, settings: wallOnly) == false && !m.isMonitoring,
              "Show music off + wallpaper on ⇒ nothing to show, no monitoring")
        var wallCard = MusicSpec(); wallCard.cardOnWallpaper = true
        check(wallCard.needsMonitoring && wallCard.drawsOnWallpaper, "Corner (default) + wallpaper on ⇒ monitoring")
        var full = MusicSpec(); full.setDisplay(.fullScreen)
        check(full.needsMonitoring && full.backdrop == .albumArt, "Full Screen ⇒ monitoring, Album Art behind by default")

        say("\n[13b] Show music: compatibility with 1.3 libraries (cardEnabled / takeOver)")
        func decode(_ json: String) -> MusicSpec? { try? JSONDecoder().decode(MusicSpec.self, from: Data(json.utf8)) }
        check(decode("{}")?.displayMode == .corner, "no fields ⇒ Corner (the default)")
        check(decode(#"{"cardEnabled":false}"#)?.displayMode == .off, "cardEnabled false ⇒ Off")
        check(decode(#"{"takeOver":true}"#)?.displayMode == .fullScreen, "takeOver true ⇒ Full Screen")
        check(decode(#"{"cardEnabled":false,"takeOver":true}"#)?.displayMode == .fullScreen,
              "card off + takeOver ⇒ Full Screen (the explicit full-screen choice wins)")
        check(decode(#"{"cardEnabled":true,"takeOver":false}"#)?.displayMode == .corner, "card on, no takeOver ⇒ Corner")
        check(decode(#"{"display":"off","takeOver":true}"#)?.displayMode == .off, "a stored display wins over the legacy fields")
        check(decode(#"{"display":"sideways"}"#)?.displayMode == .corner, "an unknown display decodes as Corner")
        check(decode(#"{"fullBackdrop":"screensaver"}"#)?.backdrop == .screensaver
              && decode("{}")?.backdrop == .albumArt, "Behind the music: stored / Album Art by default")
        var w = MusicSpec(); w.setDisplay(.fullScreen)
        check(w.takeOver == true && w.cardEnabled == nil, "writing Full Screen keeps takeOver for older builds")
        w.setDisplay(.off)
        check(w.takeOver == nil && w.cardEnabled == false, "writing Off keeps cardEnabled false for older builds")
        w.setDisplay(.corner)
        check(w.takeOver == nil && w.cardEnabled == nil && w.displayMode == .corner, "writing Corner clears both")

        say("\n[13c] MusicPresentation: one decision for every host")
        var playing = MusicState(); playing.title = "Song"; playing.isPlaying = true
        playing.duration = 200; playing.position = 10; playing.positionAt = Date().timeIntervalSince1970
        let song = MusicSnapshot(state: playing, artwork: nil, revision: 1)
        let style = Preset(name: "Liquid Chrome", effects: [EffectInstance(.liquidChrome)])
        let corner = MusicPresentation.resolve(settings: MusicSpec(), music: song, preset: style)
        check(corner.overlay == .card(.bottomLeft) && corner.backdrop == .none, "Corner: the corner over the style, no backdrop")
        let fullArt = MusicPresentation.resolve(settings: full, music: song, preset: style)
        check(fullArt.backdrop == .albumArt(.album) && { if case .full = fullArt.overlay { return true }; return false }(),
              "Full Screen: the Album layout over the living art")
        var veilSpec = full; veilSpec.fullBackdrop = .screensaver
        check(MusicPresentation.resolve(settings: veilSpec, music: song, preset: style).backdrop == .veil,
              "Full Screen + Your Screensaver ⇒ the veil")
        check(MusicPresentation.resolve(settings: full, music: .empty, preset: style) == .none,
              "nothing playing ⇒ just the screensaver (never a Not Playing screen)")
        check(MusicPresentation.resolve(settings: off, music: song, preset: style) == .none, "Show music off ⇒ nothing")
        check(MusicPresentation.resolve(settings: full, music: song, preset: style, surface: .wallpaper) == .none,
              "wallpaper without Also on the live wallpaper ⇒ nothing")
        var paused = playing; paused.isPlaying = false; paused.pausedAt = Date().timeIntervalSince1970 - 400
        check(MusicPresentation.resolve(settings: full, music: MusicSnapshot(state: paused, artwork: nil, revision: 2),
                                        preset: style) == .none, "paused past the 5-min linger ⇒ back to the screensaver")
        let legacy = SceneCatalog.musicPresets[0]
        let legacyIdle = MusicPresentation.resolve(settings: off, music: .empty, preset: legacy)
        let legacyPlaying = MusicPresentation.resolve(settings: off, music: song, preset: legacy)
        check(legacyIdle == .none && legacyPlaying.backdrop == .none
              && { if case .full = legacyPlaying.overlay { return true }; return false }(),
              "a legacy Now Playing style: calm art when idle, its own foreground while playing")
        check(!DefaultPresets.makeLibrary().presets.contains(where: \.isMusicScene)
              && !DefaultPresets.offeredBuiltIns().contains(where: \.isMusicScene) && EffectKind.nowPlaying.isRetired,
              "Now Playing is no longer a style the library offers")

        // ── Phase B: Spotify "running" (fake pid), dry-run Apple Events ──
        say("\n[14] Fake-running Spotify (dry-run AE): gating, optimistic controls, position poll")
        prefix = "com.davidlam.DotStudio.selftest.\(getpid()).b."
        var optsB = opts
        optsB.notificationPrefix = prefix
        optsB.observeWorkspace = false
        optsB.pidOverride = [.spotify: getpid()]   // dry-run: never addressed
        let b = MusicMonitor(options: optsB)
        check(b.start(store: store), "start")
        check(wait(3) { b.spotify.automation == .allowed }, "permission checked for the running player only")
        check(wait(2) { b.appleEvents.attempts(.spotify) >= 1 }, "running + allowed ⇒ state-at-launch snapshot attempted (dry-run)")
        pump(0.5)
        check(b.appleEvents.attempts(.spotify) == 1 && b.appleEvents.permissionChecks(.spotify) == 1,
              "start reads the player's state exactly once (\(b.appleEvents.attempts(.spotify)) read(s), \(b.appleEvents.permissionChecks(.spotify)) permission check(s))")
        check(b.spotify.isInstalled && b.spotify.isRunning, "a running player counts as installed")
        let a0 = b.appleEvents.attempts(.spotify)
        spotify(["Name": "Blinding Lights", "Artist": "The Weeknd", "Album": "After Hours",
                 "Duration": 200_040, "Track ID": "spotify:track:0VjIjW4GlUZAMYd2vXMi3b",
                 "Playback Position": 30.0, "Player State": "Playing"])
        check(wait(15) { current?.title == "Blinding Lights" && current?.artwork != nil }, "track + cover with AE dry-run (falls back to oEmbed)")
        check(b.appleEvents.attempts(.spotify) > a0, "artwork tried via Apple Events first (\(b.appleEvents.attempts(.spotify) - a0) attempt(s), dry-run)")
        check(b.appleEvents.attempts(.music) == 0 && b.appleEvents.permissionChecks(.music) == 0, "Music not running ⇒ 0 events to Music")

        let tc = Date()
        check(b.playPause(), "playPause() accepted")
        check(b.state.isPlaying == false && b.isControlPending, "optimistic: paused immediately (pending window open)")
        check(wait(2) { current?.isPlaying == false }, "optimistic pause written to music.json")
        spotify(["Name": "Blinding Lights", "Track ID": "spotify:track:0VjIjW4GlUZAMYd2vXMi3b", "Playback Position": 31.0, "Player State": "Playing"])
        pump(0.4)
        check(Date().timeIntervalSince(tc) < 1.5 && b.state.isPlaying == false, "stale 'Playing' inside 1.5 s ignored (no flicker)")
        pump(max(0, 1.6 - Date().timeIntervalSince(tc)))
        spotify(["Name": "Blinding Lights", "Track ID": "spotify:track:0VjIjW4GlUZAMYd2vXMi3b", "Playback Position": 32.0, "Player State": "Playing"])
        check(wait(2) { b.state.isPlaying == true }, "after the window the player's report wins")
        let before = b.appleEvents.attempts(.spotify)
        check(b.next(), "next() accepted")
        check(wait(2) { b.appleEvents.attempts(.spotify) > before }, "next() sent through the AE queue (dry-run)")

        b.beginPositionUpdates()
        check(b.isPollingPosition, "beginPositionUpdates starts the 1 s poll (AE allowed)")
        pump(3.3)
        check(b.pollTicks >= 3, "poll ticked \(b.pollTicks)× in 3.3 s")
        b.endPositionUpdates()
        check(!b.isPollingPosition, "endPositionUpdates stops it")

        say("\n[15] Idle CPU")
        let cpu0 = cpuSeconds()
        let ticks0 = b.pollTicks
        let top = Process()
        top.executableURL = URL(fileURLWithPath: "/usr/bin/top")
        top.arguments = ["-l", "3", "-s", "2", "-pid", String(getpid()), "-stats", "pid,cpu,threads,command"]
        let pipe = Pipe()
        top.standardOutput = pipe
        try? top.run()
        idle(8.0)
        top.waitUntilExit()
        let cpu = cpuSeconds() - cpu0
        let topOut = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        let topLines = topOut.split(separator: "\n").filter { $0.hasPrefix(String(getpid())) }
        say("  top: " + topLines.map { String($0) }.joined(separator: " | "))
        check(cpu < 0.08, "idle 8 s with monitoring on: \(String(format: "%.3f", cpu)) s CPU (\(String(format: "%.2f", cpu / 8 * 100)) %)")
        check(b.pollTicks == ticks0, "no polling while no view observes progress")

        b.playerQuit(.spotify)
        check(wait(2) { current?.hasTrack == false }, "player quit (workspace terminate) ⇒ clear")
        b.stop()

        // ── Phase C: the optimistic play/pause window never outvotes the player for long ──
        say("\n[16] Play/pause window vs. real player changes (fake-running Spotify, dry-run AE)")
        prefix = "com.davidlam.DotStudio.selftest.\(getpid()).c."
        var optsC = optsB
        optsC.notificationPrefix = prefix
        optsC.art.networkEnabled = false
        let c = MusicMonitor(options: optsC)
        check(c.start(store: store), "start")
        func fake(_ name: String, _ id: String, _ state: String, _ pos: Double) -> [String: Any] {
            ["Name": name, "Artist": "Tester", "Album": "Window", "Duration": 240_000,
             "Track ID": "spotify:track:FAKEFAKEFAKEFAKEFAKE" + id, "Playback Position": pos, "Player State": state]
        }
        spotify(fake("Track A", "0A", "Playing", 30))
        check(wait(3) { current?.title == "Track A" && current?.isPlaying == true }, "Track A playing")
        check(c.playPause() && c.state.isPlaying == false, "DotStudio pause (optimistic)")
        pump(0.3)
        spotify(fake("Track B", "0B", "Playing", 0))     // …then Next in Spotify: B starts playing
        check(wait(3) { current?.title == "Track B" }, "Track B reported inside the window")
        s = current
        check(s?.isPlaying == true && s?.pausedAt == nil && c.state.isPlaying == true, "a new track inside the window wins: B is PLAYING, no pausedAt")
        check(!c.isControlPending, "…and the play/pause window is closed")
        pump(0.5)
        let tB = Date().timeIntervalSince1970
        check(c.playPause() && c.state.isPlaying == false, "pause B in DotStudio")
        pump(0.3)
        let tPlay = Date().timeIntervalSince1970
        spotify(fake("Track B", "0B", "Playing", 1.0))   // …then play in Spotify, same track
        pump(0.3)
        check(c.state.isPlaying == false && current?.isPlaying == false, "inside the window the contradicting report is held back (no flicker)")
        check(wait(2.5) { current?.isPlaying == true }, "when the window closes the player's last word applies: PLAYING (no further notification)")
        s = current
        check(s?.pausedAt == nil && near(s.map { $0.elapsed() }, 1.0 + (Date().timeIntervalSince1970 - tPlay), 0.4),
              "…with its position carried forward (\(String(format: "%.2f", s?.elapsed() ?? -1)) s)")
        check(s?.isVisible(at: Date().addingTimeInterval(330), lingerMinutes: 5) == true, "still visible 5.5 min later (playing, not a 5-min paused linger)")
        _ = tB
        check(c.playPause() && c.isControlPending, "pause again (window open)")
        check(c.next() && !c.isControlPending, "next() ends the window: the next report is about the new track")
        c.stop()

        // ── Phase D: the cover wait (fresh cache, real network) ──
        say("\n[17] Cover wait: in-app state + artwork move together; bursts land with their cover; clicks show at once")
        prefix = "com.davidlam.DotStudio.selftest.\(getpid()).d."
        var optsD = optsB
        optsD.notificationPrefix = prefix
        optsD.cacheDir = out.appendingPathComponent("cache-d", isDirectory: true)
        let d = MusicMonitor(options: optsD)
        check(d.start(store: store), "start (fresh artwork cache)")
        spotify(["Name": "Never Gonna Give You Up", "Artist": "Rick Astley", "Album": "Whenever You Need Somebody", "Duration": 213_573,
                 "Track ID": "spotify:track:4cOdK2wGLETKBW3PvgPWqT", "Playback Position": 1.0, "Player State": "Playing"])
        check(wait(15) { d.artwork != nil && d.state.title == "Never Gonna Give You Up" }, "first track settles with its cover")
        spotify(["Name": "Shape of You", "Artist": "Ed Sheeran", "Album": "÷ (Deluxe)", "Duration": 233_713,
                 "Track ID": "spotify:track:7qiZfU4dY1lWllzX7mPBI3", "Playback Position": 0.0, "Player State": "Playing"])
        var samples = 0, mismatched = 0
        let tm0 = Date()
        while Date().timeIntervalSince(tm0) < 2.5 {
            pump(0.02)
            samples += 1
            let pairOK = (d.state.artwork == nil) == (d.artwork == nil)
            if !pairOK || (d.state.title == "Never Gonna Give You Up" && d.artwork == nil) { mismatched += 1 }
        }
        check(mismatched == 0, "published (state, artwork) always a matching pair: \(mismatched) of \(samples) samples off")
        // (a live lookup: its time is the network's, so wait for the cover itself; and a track whose
        // answer always has one — Spotify leaves it out of some, now and then)
        check(wait(15) { d.state.title == "Shape of You" && d.artwork != nil }, "settles on the next track with its cover")

        // Skip burst: every music.json version a renderer could see.
        var versions: [String] = []
        _ = feed.poll()                                  // start from what's on disk now
        var lastRev = feed.revision
        func sample() {
            if feed.poll() || feed.revision != lastRev {
                lastRev = feed.revision
                versions.append("\(feed.state?.title ?? "∅") art=\(feed.state?.artwork == nil ? "none" : "yes")")
            }
        }
        for i in 0..<5 {
            spotify(fake("Burst \(i)", String(format: "%02d", 20 + i), "Playing", 0))
            let e = Date().addingTimeInterval(0.2)
            while Date() < e { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)); sample() }
        }
        spotify(["Name": "Blinding Lights", "Artist": "The Weeknd", "Album": "After Hours", "Duration": 200_040,
                 "Track ID": "spotify:track:0VjIjW4GlUZAMYd2vXMi3b", "Playback Position": 0.0, "Player State": "Playing"])
        let eb = Date().addingTimeInterval(4)
        while Date() < eb { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01)); sample() }
        say("  versions: " + versions.joined(separator: " | "))
        check(versions.last == "Blinding Lights art=yes", "burst settles on the landed track with its cover")
        check(!versions.contains("Blinding Lights art=none"), "the landed track is never written without its cover (its wait restarts)")
        check(versions.count <= 2, "6 tracks in ~1 s coalesced into \(versions.count) renderer-visible version(s)")

        spotify(fake("Song D", "0D", "Playing", 0))      // fake id: its lookup takes ~0.5 s and finds nothing
        pump(0.15)
        let clickOK = d.playPause()
        check(clickOK && d.state.title == "Song D" && d.state.isPlaying == false,
              "a click during the cover wait shows at once (\(d.state.title ?? "nil"), playing \(d.state.isPlaying ?? false))")
        check(wait(2) { current?.title == "Song D" && current?.isPlaying == false }, "…and reaches music.json")
        d.stop()

        say("\n[18] Offline cover lookups: not a miss, retried")
        let offDir = out.appendingPathComponent("cache-offline", isDirectory: true)
        var offCfg = MusicArtworkResolver.Config()
        offCfg.simulateOffline = true
        let res = MusicArtworkResolver(cacheDir: offDir, config: offCfg) { _ in nil }
        var lreq = MusicArtRequest(source: .music, trackKey: "music|music:00000000000000AB")
        lreq.trackID = "music:00000000000000AB"; lreq.title = "Wonderwall"; lreq.artist = "Oasis"
        lreq.album = "(What's the Story) Morning Glory?"; lreq.isLocal = true
        let o1 = awaitOutcome(res, lreq)
        check(o1?.isFailure == true, "offline local-file search ⇒ .failed (not 'no artwork')")
        _ = awaitValue { await res.setSimulateOffline(false) }
        let o2 = awaitOutcome(res, lreq)
        check(o2?.result != nil, "back online, the same track is looked up again (no 30-min miss recorded) → found")

        prefix = "com.davidlam.DotStudio.selftest.\(getpid()).e."
        var optsE = opts
        optsE.notificationPrefix = prefix
        optsE.observeWorkspace = false
        optsE.cacheDir = out.appendingPathComponent("cache-e", isDirectory: true)
        optsE.art.simulateOffline = true
        optsE.artRetryDelays = [1.0, 2.0]
        let e = MusicMonitor(options: optsE)
        check(e.start(store: store), "start (offline)")
        spotify(["Name": "Never Gonna Give You Up", "Artist": "Rick Astley", "Album": "Whenever You Need Somebody", "Duration": 213_573,
                 "Track ID": "spotify:track:4cOdK2wGLETKBW3PvgPWqT", "Playback Position": 3.0, "Player State": "Playing"])
        check(wait(5) { current?.title == "Never Gonna Give You Up" && current?.artwork == nil && (awaitStats(e)?.networkFailures ?? 0) >= 1 },
              "offline: track shown with a placeholder (lookup failed)")
        _ = awaitValue { await e.resolver?.setSimulateOffline(false) }
        check(wait(10) { current?.artwork != nil && e.artwork != nil }, "network back: the cover is retried and arrives — no new track or report needed")
        e.stop()

        // ── Phase G: review fixes — permission prompt, failed reads, sleep/wake, heartbeat ──
        func track(_ name: String, _ id: String, _ state: String, _ pos: Double, duration: Int = 240_000) -> [String: Any] {
            ["Name": name, "Artist": "Tester", "Album": "Fixes", "Duration": duration,
             "Track ID": "spotify:track:FAKEFAKEFAKEFAKEFAKE" + id, "Playback Position": pos, "Player State": state]
        }
        var optsG = optsB
        optsG.art.networkEnabled = false
        optsG.autoRequestsAutomation = false
        optsG.appleEvents.dryRunStatus = [.spotify: .notDetermined]
        optsG.appleEvents.dryRunAnswer = .denied
        optsG.appleEvents.dryRunAnswerDelay = 3.0

        say("\n[20] Click → Automation prompt answered 'Don't Allow' AFTER the 1.5 s window → back to the player's state")
        prefix = "com.davidlam.DotStudio.selftest.\(getpid()).g1."
        var optsG1 = optsG
        optsG1.notificationPrefix = prefix
        optsG1.pendingWindowWhileAsking = 0          // the window really closes before the answer
        let g1 = MusicMonitor(options: optsG1)
        check(g1.start(store: store), "start")
        check(wait(3) { g1.spotify.automation == .notDetermined }, "Spotify: Automation not determined yet")
        spotify(track("Denied A", "D1", "Playing", 30))
        check(wait(3) { current?.title == "Denied A" && current?.isPlaying == true }, "Denied A playing")
        let tg1 = Date().timeIntervalSince1970
        check(g1.playPause() && g1.state.isPlaying == false && g1.isAskingAutomation(.spotify), "click: optimistic pause, macOS prompt up")
        pump(2.0)
        check(!g1.isControlPending && current?.isPlaying == false, "window closed (no hold), still showing the optimistic pause")
        check(wait(3) { current?.isPlaying == true }, "denied ⇒ music.json back to PLAYING (the player never paused)")
        s = current
        check(s?.pausedAt == nil && near(s.map { $0.elapsed() }, 30 + (Date().timeIntervalSince1970 - tg1), 0.5),
              "…position carried forward from the player's last report (\(String(format: "%.2f", s?.elapsed() ?? -1)) s)")
        check(g1.spotify.automation == .denied && g1.appleEvents.sentCommands(.spotify).isEmpty, "Automation denied, no command sent")
        g1.stop()

        say("\n[20b] Same, default options: the window is held open while the prompt is up")
        prefix = "com.davidlam.DotStudio.selftest.\(getpid()).g2."
        var optsG2 = optsG
        optsG2.notificationPrefix = prefix
        let g2 = MusicMonitor(options: optsG2)
        check(g2.start(store: store), "start")
        spotify(track("Denied B", "D2", "Playing", 50))
        check(wait(3) { current?.title == "Denied B" && current?.isPlaying == true && g2.spotify.automation == .notDetermined }, "Denied B playing")
        check(g2.playPause() && g2.state.isPlaying == false, "click: optimistic pause")
        pump(1.0)
        spotify(track("Denied B", "D2", "Playing", 51))     // the player still says Playing
        pump(1.0)
        check(g2.isControlPending && g2.state.isPlaying == false, "2 s in, prompt still up: window held open, stale 'Playing' held back")
        check(wait(3) { current?.isPlaying == true && !g2.isControlPending }, "denied ⇒ PLAYING again")
        g2.stop()

        say("\n[21] The prompt has its own queue: the other player, reads and art keep flowing; clicks meanwhile coalesce")
        prefix = "com.davidlam.DotStudio.selftest.\(getpid()).g3."
        var optsG3 = optsG
        optsG3.notificationPrefix = prefix
        optsG3.pidOverride = [.spotify: getpid(), .music: getpid()]
        optsG3.autoRequestsAutomation = true
        optsG3.appleEvents.dryRunAnswer = .allowed
        let g3 = MusicMonitor(options: optsG3)
        check(g3.start(store: store), "start (Spotify not determined, Music allowed)")
        check(wait(3) { g3.spotify.automation == .notDetermined && g3.music.automation == .allowed }, "silent checks done")
        spotify(track("Asking", "A3", "Playing", 10))
        check(wait(3) { g3.isAskingAutomation(.spotify) }, "first sign of Spotify playback ⇒ the prompt is up")
        let musicBefore = g3.appleEvents.attempts(.music)
        music(["Name": "Other Player", "Artist": "Elsewhere", "Album": "Q", "Total Time": 200_000, "Player State": "Playing",
               "PersistentID": NSNumber(value: Int64(0x5151))])
        check(wait(1.0) { g3.appleEvents.attempts(.music) > musicBefore } && g3.isAskingAutomation(.spotify),
              "while Spotify's prompt is up, Music's reads + art go out at once (\(g3.appleEvents.attempts(.music) - musicBefore) event(s) in ≤ 1 s)")
        check(g3.next(.spotify) && g3.next(.spotify) && g3.next(.spotify), "3× Next while asking")
        check(g3.playPause(.spotify) && g3.playPause(.spotify), "2× play/pause while asking (a net no-op)")
        pump(0.3)
        check(g3.appleEvents.sentCommands(.spotify).isEmpty && g3.appleEvents.permissionRequests(.spotify) == 1,
              "nothing queued behind the prompt, and no second prompt (\(g3.appleEvents.permissionRequests(.spotify)) request)")
        check(wait(4) { g3.spotify.automation == .allowed }, "prompt answered: allowed")
        pump(0.5)
        check(g3.appleEvents.sentCommands(.spotify) == [.next], "after the answer: ONE Next sent, the toggles cancelled (\(g3.appleEvents.sentCommands(.spotify).map(\.rawValue)))")

        say("\n[22] A control stuck behind a hung player is dropped, not fired late")
        let sentBefore = g3.appleEvents.sentCommands(.spotify).count
        music(["Player State": "Stopped"])
        spotify(track("Asking", "A3", "Playing", 20))
        check(wait(3) { !g3.music.hasTrack && g3.activeSource == .spotify && g3.state.title == "Asking" && g3.state.isPlaying == true },
              "Music stopped; Spotify active and playing")
        pump(0.3)                                       // the Playing report lands before the click
        g3.appleEvents.queue.async { Thread.sleep(forTimeInterval: 2.6) }     // a player that doesn't answer
        check(g3.playPause(.spotify) && g3.state.isPlaying == false, "click while the queue is blocked: optimistic pause")
        check(wait(5) { g3.state.isPlaying == true }, "the command waited > 2 s ⇒ dropped, and the card shows the player's state again")
        pump(0.3)
        check(g3.appleEvents.sentCommands(.spotify).count == sentBefore, "…nothing sent late")

        say("\n[23] Apple Events reads with a failed event are not ingested")
        let keep = g3.state
        var badRead = MusicReport(source: .spotify, origin: .appleEvents)
        badRead.state = .playing; badRead.hasTrackFields = true; badRead.position = 0      // nil title/id, position 0
        g3.snapshotRead(badRead, errorCode: -1712, source: .spotify, reason: "test")
        check(g3.state.title == keep.title && g3.state.trackID == keep.trackID && g3.state.position == keep.position,
              "snapshot with a timed-out event: track, id and position untouched")
        check(g3.positionRead((.playing, 0), errorCode: -609, source: .spotify) == false && g3.state.position == keep.position,
              "position read with a failed event: dropped (bar doesn't jump to 0)")
        g3.snapshotRead(badRead, errorCode: 0, source: .spotify, reason: "test")
        check(g3.state.title == keep.title && g3.state.hasTrack, "nil track fields from a 'successful' read don't clear the track")
        check(g3.positionRead((.paused, 25), errorCode: 0, source: .spotify) && g3.state.isPlaying == false && near(g3.state.position, 25, 0.01),
              "a good read still applies (paused at 25 s)")

        say("\n[24] Sleep / wake: the sleep isn't counted as playback")
        spotify(track("Sleeper", "S4", "Playing", 30))
        check(wait(3) { current?.title == "Sleeper" && current?.isPlaying == true }, "Sleeper playing at 30 s")
        let atBefore = current?.positionAt ?? 0
        let reads0 = g3.appleEvents.attempts(.spotify)
        let tSleep = Date()
        g3.systemWillSleep(at: tSleep)
        g3.systemDidWake(at: tSleep.addingTimeInterval(600))
        g3.flushWrites()
        s = current
        let wakeNow = Date().addingTimeInterval(600)
        check(near(s?.positionAt, atBefore + 600, 0.5), "positionAt shifted by the 10 min sleep (written at once)")
        check(near(s.map { $0.elapsed(at: wakeNow) }, 30 + Date().timeIntervalSince(tSleep) + (tSleep.timeIntervalSince1970 - atBefore), 1.0)
              && s?.isVisible(at: wakeNow, lingerMinutes: 5) == true,
              "at wake the bar is where it was (\(String(format: "%.1f", s?.elapsed(at: wakeNow) ?? -1)) s, not the end) and the card is visible")
        check(wait(2) { g3.appleEvents.attempts(.spotify) > reads0 }, "Automation allowed ⇒ the exact state is re-read on wake")
        g3.stop()

        say("\n[25] Heartbeat: a playing stream's music.json stays fresh")
        prefix = "com.davidlam.DotStudio.selftest.\(getpid()).g4."
        var optsG4 = opts
        optsG4.notificationPrefix = prefix
        optsG4.observeWorkspace = false
        optsG4.art.networkEnabled = false
        optsG4.heartbeatInterval = 1.0
        let g4 = MusicMonitor(options: optsG4)
        check(g4.start(store: store), "start (heartbeat 1 s)")
        music(["Name": "Night Radio", "Artist": "Live", "Player State": "Playing", "PersistentID": NSNumber(value: Int64(78))])
        check(wait(3) { current?.title == "Night Radio" && current?.duration == nil }, "a stream is playing")
        let u0 = current?.updatedAt ?? 0
        check(current?.heartbeat == 1.0, "music.json promises the heartbeat (1 s)")
        check(wait(3.5) { (current?.updatedAt ?? 0) >= u0 + 1.5 }, "updatedAt refreshed with no new report (\(String(format: "%.1f", (current?.updatedAt ?? 0) - u0)) s later)")
        check(current?.isVisible(lingerMinutes: 5) == true && current?.isVisible(at: Date().addingTimeInterval(60), lingerMinutes: 5) == false,
              "fresh = visible; a minute without a heartbeat = stale")
        music(["Name": "Night Radio", "Artist": "Live", "Player State": "Paused", "PersistentID": NSNumber(value: Int64(78))])
        check(wait(2) { current?.isPlaying == false }, "paused")
        let hb = g4.heartbeats
        pump(2.5)
        check(g4.heartbeats == hb, "no heartbeat while paused")
        g4.stop()

        say("\n[19] App quit clears music.json")
        prefix = "com.davidlam.DotStudio.selftest.\(getpid()).f."
        var optsF = opts
        optsF.notificationPrefix = prefix
        optsF.observeWorkspace = false
        optsF.art.networkEnabled = false
        let f = MusicMonitor(options: optsF)
        check(f.start(store: store), "start")
        music(["Name": "Radio Station", "Artist": "Live", "Player State": "Playing", "PersistentID": NSNumber(value: Int64(77))])
        check(wait(3) { current?.title == "Radio Station" && current?.isPlaying == true && current?.duration == nil }, "a stream (no duration) is playing")
        check(current?.isVisible(at: Date().addingTimeInterval(300), lingerMinutes: 5) == true
              && current?.isVisible(at: Date().addingTimeInterval(864_000), lingerMinutes: 5) == false,
              "a stream stays visible between heartbeats, and goes stale once they stop (crash / force quit)")
        NotificationCenter.default.post(name: NSApplication.willTerminateNotification, object: nil)
        s = current
        check(s?.hasTrack == false && s?.isPlaying != true && !f.isMonitoring, "willTerminate ⇒ empty music.json on disk before returning, monitoring off")

        let logText = (try? String(contentsOf: storeDir.appendingPathComponent("debug.log"), encoding: .utf8)) ?? ""
        check(logText.contains("[music") && logText.contains("track →") && logText.contains("active source →"),
              "transitions logged to the debug log (\(logText.split(separator: "\n").count) lines)")
        try? FileManager.default.copyItem(at: storeDir.appendingPathComponent("debug.log"), to: out.appendingPathComponent("debug.log"))
        return finish()
    }

    private static func finish() -> Int32 {
        say("\n\(passed) passed, \(failed.count) failed")
        for f in failed { say("  FAILED: \(f)") }
        return failed.isEmpty ? 0 : 1
    }

    private static func awaitOutcome(_ r: MusicArtworkResolver, _ req: MusicArtRequest) -> MusicArtOutcome? {
        awaitValue { await r.resolve(req) }
    }

    static func awaitValue<T>(_ body: @escaping @MainActor () async -> T) -> T? {
        var result: T?
        var done = false
        Task { @MainActor in result = await body(); done = true }
        wait(20) { done }
        return result
    }

    private static func awaitStats(_ m: MusicMonitor) -> MusicArtStats? {
        var result: MusicArtStats?
        var done = false
        Task { @MainActor in result = await m.artStats(); done = true }
        wait(5) { done }
        return result
    }

    private static func cpuSeconds() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec) + Double(u.ru_utime.tv_usec) / 1e6 + Double(u.ru_stime.tv_sec) + Double(u.ru_stime.tv_usec) / 1e6
    }
}
