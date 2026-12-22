//  MediaSource.swift — turns an image or video file into a Metal texture per frame.

import Metal
import MetalKit
import AVFoundation
import CoreVideo
import ImageIO
import simd

protocol MediaSource: AnyObject {
    var size: CGSize { get }
    func currentTexture() -> MTLTexture?
}

/// A still image, decoded once.
final class ImageSource: MediaSource {
    private var texture: MTLTexture?
    private(set) var size: CGSize
    private let lock = NSLock()
    private var loading = false

    private static let loaderOptions: [MTKTextureLoader.Option: Any] = [
        .SRGB: false,
        .textureUsage: NSNumber(value: MTLTextureUsage.shaderRead.rawValue),
        .origin: MTKTextureLoader.Origin.topLeft.rawValue
    ]

    init?(url: URL, device: MTLDevice) {
        let loader = MTKTextureLoader(device: device)
        guard let t = try? loader.newTexture(URL: url, options: Self.loaderOptions) else { return nil }
        texture = t
        size = CGSize(width: t.width, height: t.height)
    }

    /// Decodes off the calling thread (the screensaver draws every display on its one main
    /// thread: a 24 MP photo decoded there stalled them all), at most `maxPixel` on its long
    /// side. `currentTexture()` is nil until it's there (`isLoading`); a file that can't be read
    /// stays nil with `isLoading` false.
    init(loading url: URL, device: MTLDevice, maxPixel: Int = 6144) {
        size = .zero
        loading = true
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let t = autoreleasepool { () -> MTLTexture? in
                let opts = [kCGImageSourceShouldCache: false] as CFDictionary
                guard let src = CGImageSourceCreateWithURL(url as CFURL, opts) else { return nil }
                let thumb: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                              kCGImageSourceCreateThumbnailWithTransform: true,
                                              kCGImageSourceShouldCacheImmediately: true,
                                              kCGImageSourceThumbnailMaxPixelSize: maxPixel]
                guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, thumb as CFDictionary) else { return nil }
                return Self.texture(cg, device: device)
            }
            guard let self else { return }
            self.lock.lock()
            self.texture = t
            if let t { self.size = CGSize(width: t.width, height: t.height) }
            self.loading = false
            self.lock.unlock()
        }
    }

    /// A CGImage as raw sRGB RGBA8 values (what MTKTextureLoader makes of a file with SRGB off),
    /// drawn into a known layout first: a decoder's thumbnail can be alpha-first, which the
    /// loader's CGImage path reads with its channels shifted.
    private static func texture(_ cg: CGImage, device: MTLDevice) -> MTLTexture? {
        let w = cg.width, h = cg.height
        guard w > 0, h > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: false)
        d.usage = .shaderRead
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        t.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
        return t
    }

    /// An asynchronous decode still running.
    var isLoading: Bool { lock.lock(); defer { lock.unlock() }; return loading }

    func currentTexture() -> MTLTexture? { lock.lock(); defer { lock.unlock() }; return texture }
}

// MARK: - A display's colour or picture (Settings › Displays)

/// What a display plays when its screensaver or wallpaper is a solid colour or a still picture
/// (DisplayContent.color / .image, Shared/DisplaySetup.swift) instead of a style: a style with
/// no effects over a source — a gradient whose two colours are the same (no drift), or the
/// picture as an `.image` source in its fill / fit / stretch. Fixed ids, so a renderer handed
/// the same again never sees a new style. Nothing in either changes over time: the hosts draw
/// one frame and stop (the saver's hold, WallpaperPacing's `.still`).
enum DisplayStill {
    static let colorPreset: Preset = {
        var p = Preset(name: "Colour", effects: [])
        p.id = UUID(uuidString: "D15C0100-0000-4000-8000-000000000001")!
        return p
    }()
    static let imagePreset: Preset = {
        var p = Preset(name: "Picture", effects: [])
        p.id = UUID(uuidString: "D15C0100-0000-4000-8000-000000000002")!
        return p
    }()

    /// A built-in photo in a source's mediaFilename: "@builtin/<file>" — a "/" no media file
    /// name can hold (DisplayImage.isSafeName), so it never names a file in media/.
    static let builtInPrefix = "@builtin/"

    static func isStill(_ p: Preset) -> Bool { p.id == colorPreset.id || p.id == imagePreset.id }

    /// The style and source for a colour or a picture; nil for a style or off. A picture that
    /// can't be found (a media file deleted, a built-in this build doesn't carry) plays black.
    static func play(_ c: DisplayContent, store: SharedStore) -> (preset: Preset, source: SourceSpec)? {
        switch c {
        case .style, .off:
            return nil
        case .color:
            let rgb = c.rgb ?? (r: 0, g: 0, b: 0)
            return (colorPreset, color(RGBA(rgb.r, rgb.g, rgb.b)))
        case .image(let img):
            guard let url = img.url(in: store), FileManager.default.fileExists(atPath: url.path) else {
                return (colorPreset, color(.black))
            }
            var s = SourceSpec()
            s.kind = .image
            s.mediaFilename = img.builtIn ? builtInPrefix + img.file : img.file
            switch img.fill {
            case .fill: s.fillMode = 1
            case .fit: s.fillMode = 0
            case .stretch: s.fillMode = 2
            }
            return (imagePreset, s)
        }
    }

    /// A solid colour: the gradient pass with both ends the same, no drift.
    static func color(_ c: RGBA) -> SourceSpec {
        var s = SourceSpec()
        s.kind = .gradient
        s.colorA = c
        s.colorB = c
        s.gradientDrift = 0
        return s
    }

    /// Where a source's media file is: <store>/media/<name>, or a built-in photo (the saver's own
    /// bundle, the app's embedded saver, a tool's Photos/ — CollectionSource.builtInPhotoURLs).
    static func mediaURL(_ name: String, store: SharedStore) -> URL {
        if name.hasPrefix(builtInPrefix) {
            let file = String(name.dropFirst(builtInPrefix.count))
            if let u = CollectionSource.builtInPhotoURLs().first(where: { $0.lastPathComponent == file }) { return u }
        }
        return store.mediaURL(name)
    }
}

/// A looping, hardware-decoded video.
///
/// AVPlayerLooper never plays its template item: it queues copies of it, and a video output
/// serves only the item it was added to (copies don't inherit it). So each copy gets its own
/// output and frames come from whichever copy is playing — an output on the template alone
/// never sees a frame and the source pass falls back to the gradient. The looper also needs the
/// queue to advance at an item's end (the default), not `.none`.
final class VideoSource: MediaSource {
    private let player: AVQueuePlayer
    private var looper: AVPlayerLooper?
    private var outputs: [ObjectIdentifier: AVPlayerItemVideoOutput] = [:]
    private var cache: CVMetalTextureCache?
    private let device: MTLDevice
    private(set) var size: CGSize = CGSize(width: 1920, height: 1080)
    private let attrs: [String: Any]
    /// Counts the decoded frames handed out (a new one: the frame changed).
    private(set) var frameSerial = 0

    /// - pixelFormat: what the decoder hands over — 32BGRA (8-bit, colour-converted: the clips
    ///   and the source pass), or a 10-bit bi-planar YCbCr format for `currentPlanes()` (the
    ///   decoder's own output: no conversion, no precision lost).
    init?(url: URL, device: MTLDevice, pixelFormat: OSType = kCVPixelFormatType_32BGRA) {
        self.device = device
        attrs = [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat,
                 kCVPixelBufferMetalCompatibilityKey as String: true]
        let asset = AVURLAsset(url: url)
        let template = AVPlayerItem(asset: asset)
        player = AVQueuePlayer()
        player.isMuted = true
        looper = AVPlayerLooper(player: player, templateItem: template)
        for item in looper?.loopingPlayerItems ?? [] { _ = output(for: item) }
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)

        if let track = asset.tracks(withMediaType: .video).first {
            let s = track.naturalSize.applying(track.preferredTransform)
            size = CGSize(width: abs(s.width), height: abs(s.height))
        }
        player.play()
    }

    func setPaused(_ paused: Bool) {
        if paused { player.pause() } else { player.play() }
    }
    var isPaused: Bool { player.rate == 0 }

    /// The output on `item` (each looping copy has its own; one is added if a copy shows up late).
    private func output(for item: AVPlayerItem) -> AVPlayerItemVideoOutput {
        if let o = outputs[ObjectIdentifier(item)] { return o }
        let o = AVPlayerItemVideoOutput(pixelBufferAttributes: attrs)
        item.add(o)
        outputs[ObjectIdentifier(item)] = o
        return o
    }

    func currentTexture() -> MTLTexture? {
        guard let cache = cache, let item = player.currentItem else { return lastTexture }
        let output = output(for: item)
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: time),
              let pb = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil)
        else { return lastTexture }

        let w = CVPixelBufferGetWidth(pb), h = CVPixelBufferGetHeight(pb)
        size = CGSize(width: w, height: h)
        var cvTex: CVMetalTexture?
        let status = CVMetalTextureCacheCreateTextureFromImage(
            kCFAllocatorDefault, cache, pb, nil, .bgra8Unorm, w, h, 0, &cvTex)
        guard status == kCVReturnSuccess, let cvTex, let tex = CVMetalTextureGetTexture(cvTex) else {
            return lastTexture
        }
        // keep the CVMetalTexture (and its buffer) alive while the GPU may still read the frame
        lastCVTexture = cvTex
        lastTexture = tex
        CVMetalTextureCacheFlush(cache, 0)
        return tex
    }

    private var lastTexture: MTLTexture?
    private var lastCVTexture: CVMetalTexture?
    /// A frame has come (currentTexture returns one from here on, paused or not).
    var hasFrame: Bool { lastTexture != nil }

    /// The newest frame as its YCbCr planes (a VideoSource made with a bi-planar pixel format),
    /// or the last one while no new frame is due.
    func currentPlanes() -> YCbCrFrame? {
        guard let cache = cache, let item = player.currentItem else { return lastPlanes }
        let output = output(for: item)
        let time = output.itemTime(forHostTime: CACurrentMediaTime())
        guard output.hasNewPixelBuffer(forItemTime: time),
              let pb = output.copyPixelBuffer(forItemTime: time, itemTimeForDisplay: nil) else { return lastPlanes }
        frameSerial += 1
        if let f = YCbCrFrame(pb, cache: cache, serial: frameSerial) { lastPlanes = f }
        CVMetalTextureCacheFlush(cache, 0)
        return lastPlanes
    }
    private var lastPlanes: YCbCrFrame?
}

/// One decoded frame of a 10-bit bi-planar YCbCr video as Metal textures, zero-copy: luma
/// (r16Unorm) and the half-size chroma plane (rg16Unorm), with the conversion to R'G'B' its
/// tags call for (`rows`: rgb[i] = dot(rows[i].xyz, (y, cb, cr)) + rows[i].w on the raw samples).
/// Keeps its pixel buffer alive while the GPU may read it.
struct YCbCrFrame {
    let luma: MTLTexture
    let chroma: MTLTexture
    let rows: (simd_float4, simd_float4, simd_float4)
    let serial: Int
    private let keep: [AnyObject]

    static let videoRange = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
    static let fullRange = kCVPixelFormatType_420YpCbCr10BiPlanarFullRange

    init?(_ pb: CVPixelBuffer, cache: CVMetalTextureCache, serial: Int) {
        let fmt = CVPixelBufferGetPixelFormatType(pb)
        guard fmt == Self.videoRange || fmt == Self.fullRange, CVPixelBufferGetPlaneCount(pb) == 2 else { return nil }
        var y: CVMetalTexture?, c: CVMetalTexture?
        let w0 = CVPixelBufferGetWidthOfPlane(pb, 0), h0 = CVPixelBufferGetHeightOfPlane(pb, 0)
        let w1 = CVPixelBufferGetWidthOfPlane(pb, 1), h1 = CVPixelBufferGetHeightOfPlane(pb, 1)
        guard CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, pb, nil, .r16Unorm, w0, h0, 0, &y) == kCVReturnSuccess,
              CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, pb, nil, .rg16Unorm, w1, h1, 1, &c) == kCVReturnSuccess,
              let y, let c, let ty = CVMetalTextureGetTexture(y), let tc = CVMetalTextureGetTexture(c) else { return nil }
        luma = ty; chroma = tc
        self.serial = serial
        let matrix = CVBufferCopyAttachment(pb, kCVImageBufferYCbCrMatrixKey, nil) as? String
        rows = YCbCrFrame.rows(matrix: matrix, fullRange: fmt == Self.fullRange)
        keep = [pb, y, c]
    }

    /// The pixel format to decode a video to (its own range; video range when untagged).
    static func pixelFormat(for track: AVAssetTrack?) -> OSType {
        guard let fd = track?.formatDescriptions.first else { return videoRange }
        let full = CMFormatDescriptionGetExtension(fd as! CMFormatDescription,
                                                   extensionKey: kCMFormatDescriptionExtension_FullRangeVideo) as? Bool
        return full == true ? fullRange : videoRange
    }

    /// Y'CbCr (10 bits in the top of 16, read as unorm) → R'G'B' for the tagged matrix (BT.709
    /// when untagged: the film toolkit tags its layers BT.709).
    static func rows(matrix: String?, fullRange: Bool) -> (simd_float4, simd_float4, simd_float4) {
        let kr: Float, kb: Float
        if matrix == kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String { kr = 0.299; kb = 0.114 }
        else if matrix == kCVImageBufferYCbCrMatrix_ITU_R_2020 as String { kr = 0.2627; kb = 0.0593 }
        else { kr = 0.2126; kb = 0.0722 }
        let kg = 1 - kr - kb
        let code: Float = 65535.0 / 64.0                  // unorm16 → the 10-bit code value
        // y' = ys·s_y + yo ; cb' = cs·s_cb + co (cr alike)
        let ys = fullRange ? code / 1023 : code / 876, yo: Float = fullRange ? 0 : -64.0 / 876
        let cs = fullRange ? code / 1023 : code / 896, co: Float = fullRange ? -512.0 / 1023 : -512.0 / 896
        let crR = 2 * (1 - kr), cbB = 2 * (1 - kb)
        let cbG = -2 * kb * (1 - kb) / kg, crG = -2 * kr * (1 - kr) / kg
        func row(_ a: Float, _ b: Float) -> simd_float4 {   // y' + a·cb' + b·cr'
            simd_float4(ys, a * cs, b * cs, yo + (a + b) * co)
        }
        return (row(0, crR), row(cbG, crG), row(cbB, 0))
    }

    /// The first frame of `url` (posters: one-off renders), decoded like the live video.
    static func firstFrame(_ url: URL, cache: CVMetalTextureCache) -> YCbCrFrame? {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first, let reader = try? AVAssetReader(asset: asset) else { return nil }
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat(for: track),
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { return nil }
        reader.add(out)
        guard reader.startReading(), let sb = out.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sb) else {
            reader.cancelReading(); return nil
        }
        let f = YCbCrFrame(pb, cache: cache, serial: 0)
        reader.cancelReading()
        return f
    }
}

// MARK: - Collection (photo slideshow)

/// One frame of a slideshow, as the source pass draws it: photo A cross-fading into
/// photo B, each framed by its own slow Ken Burns move.
struct SlideFrame {
    let texA: MTLTexture
    let kbA: simd_float4          // (zoom ≥ 1, panX, panY, 0); pan is −1…1 of the free travel
    let texB: MTLTexture?
    let kbB: simd_float4
    let mix: Float                // 0 = all A, 1 = all B
}

/// A position on a slideshow's timeline: seconds, and the photo-order seed (nil = the
/// source's own start — random for a live source). Renderers on the wall-clock time base
/// pass epoch seconds and seed 0, so every one of them shows the same photo and framing.
struct SlideClock: Equatable {
    var t: Double
    var seed: Int?
}

/// A slowly panning, cross-fading photo slideshow: the built-in curated set (shipped in
/// the .saver bundle) or the user's own photos from the media folder. Everything is a
/// pure function of time, so the saver, previews and thumbnails agree; photos decode on
/// a background queue one slide ahead, and only the slides on screen stay in memory.
final class CollectionSource {
    let urls: [URL]
    let filenames: [String]
    var interval: Double
    var motion: Double
    var fade: Double { min(4.0, interval * 0.35) }

    private let device: MTLDevice
    private let queue: MTLCommandQueue?        // mipmap generation
    private let maxPixel: Int
    private let evicts: Bool
    private let offset: Int
    private let lock = NSLock()
    private var cache: [Int: MTLTexture] = [:]
    private var pending: Set<Int> = []
    private var failed: Set<Int> = []
    private static let queue = DispatchQueue(label: "DotStudio.CollectionSource", qos: .utility)

    /// - Parameters:
    ///   - live: true for the saver/previews (random first photo, evict off-screen slides,
    ///     background decoding); false for thumbnails (slide 0 first, keep everything).
    ///   - maxPixel: long-edge cap for decoded photos.
    init?(spec: SourceSpec, store: SharedStore, device: MTLDevice, live: Bool, maxPixel: Int = 3200) {
        let names = spec.mediaFilenames ?? []
        let urls = names.isEmpty
            ? CollectionSource.builtInPhotoURLs()
            : names.map { store.mediaURL($0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !urls.isEmpty else { return nil }
        self.urls = urls
        self.filenames = names
        self.device = device
        self.queue = device.makeCommandQueue()
        self.interval = spec.slideInterval
        self.motion = spec.motionAmount
        self.maxPixel = maxPixel
        self.evicts = live
        self.offset = live ? Int.random(in: 0..<urls.count) : 0
    }

    func update(_ spec: SourceSpec) {
        interval = spec.slideInterval
        motion = spec.motionAmount
    }

    // MARK: Built-in set

    /// The curated photos, in slideshow order (files are numbered). The saver carries
    /// them in its own Resources/Photos; the app reads the embedded saver's copy, so the
    /// JPEGs ship once. The gallery tool keeps them next to its binary.
    static func builtInPhotoURLs() -> [URL] {
        let fm = FileManager.default
        var dirs: [URL] = []
        if let r = Bundle(for: CollectionSource.self).resourceURL { dirs.append(r.appendingPathComponent("Photos")) }
        if let r = Bundle.main.resourceURL {
            dirs.append(r.appendingPathComponent("DotStudio.saver/Contents/Resources/Photos"))
            dirs.append(r.appendingPathComponent("Photos"))
        }
        for dir in dirs {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else { continue }
            let jpgs = items.filter { ["jpg", "jpeg"].contains($0.pathExtension.lowercased()) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
            if !jpgs.isEmpty { return jpgs }
        }
        return []
    }

    // MARK: Timeline

    /// The slideshow at `t` seconds. `sync` decodes missing photos on the spot
    /// (thumbnails/export); otherwise they load in the background and the frame shows
    /// whatever is ready. `seed` fixes the photo order (nil = this source's own start).
    func frame(at t: Double, sync: Bool, seed: Int? = nil) -> SlideFrame? {
        frame(clock: SlideClock(t: t, seed: seed), sync: sync)
    }

    /// One timeline (every frame but a time-base crossfade's): `frames(at:)` without the arrays,
    /// sets and dictionary copies a frame would otherwise allocate.
    func frame(clock c: SlideClock, sync: Bool) -> SlideFrame? {
        let s = step(c)
        if evicts {
            let keep = (index(s.k - 1, s.seed), index(s.k, s.seed), index(s.k + 1, s.seed))
            lock.lock()
            // only rebuild the cache when it holds a slide this frame doesn't need (a slide change)
            if cache.keys.contains(where: { $0 != keep.0 && $0 != keep.1 && $0 != keep.2 }) {
                cache = cache.filter { $0.key == keep.0 || $0.key == keep.1 || $0.key == keep.2 }
            }
            lock.unlock()
            _ = texture(keep.2, sync: false)                 // prefetch the next photo
        }
        return frame(s, sync: sync)
    }

    private typealias Step = (k: Int, local: Double, m: Float, seed: Int)

    private func step(_ c: SlideClock) -> Step {
        let F = fade
        let tt = max(c.t, 0) + F                     // t = 0 opens fully on the first photo
        let k = Int(saturating: tt / interval, .down)
        let local = tt - Double(k) * interval
        let x = min(max(local / F, 0), 1)
        return (k, local, Float(x * x * (3 - 2 * x)), c.seed ?? offset)
    }

    private func frame(_ s: Step, sync: Bool) -> SlideFrame? {
        let iPrev = index(s.k - 1, s.seed), iCur = index(s.k, s.seed)
        var cur = texture(iCur, sync: sync)
        let prev = (s.m < 1) ? texture(iPrev, sync: sync) : nil
        if cur == nil && prev == nil { cur = texture(iCur, sync: true) }   // first frame
        let kbCur = kenBurns(slide: s.k, localTime: s.local, seed: s.seed)
        let kbPrev = kenBurns(slide: s.k - 1, localTime: s.local + interval, seed: s.seed)

        switch (prev, cur) {
        case let (p?, c?) where s.m < 1:
            return SlideFrame(texA: p, kbA: kbPrev, texB: c, kbB: kbCur, mix: s.m)
        case let (_, c?):
            return SlideFrame(texA: c, kbA: kbCur, texB: nil, kbB: kbCur, mix: 0)
        case let (p?, nil):
            return SlideFrame(texA: p, kbA: kbPrev, texB: nil, kbB: kbPrev, mix: 0)
        default:
            return nil
        }
    }

    /// Several timelines at once — the two chains of a crossfade between clocks (a renderer
    /// switching time base). Evicts only photos none of them needs, so the two never take
    /// turns throwing out each other's slides.
    func frames(at clocks: [SlideClock], sync: Bool) -> [SlideFrame?] {
        let steps = clocks.map(step)
        if evicts {
            var keep = Set<Int>()
            for s in steps { keep.formUnion([index(s.k - 1, s.seed), index(s.k, s.seed), index(s.k + 1, s.seed)]) }
            lock.lock()
            cache = cache.filter { keep.contains($0.key) }
            lock.unlock()
            for s in steps { _ = texture(index(s.k + 1, s.seed), sync: false) }   // prefetch the next photo
        }
        return steps.map { frame($0, sync: sync) }
    }

    private func index(_ slide: Int, _ seed: Int) -> Int {
        let n = urls.count
        return ((slide % n + seed % n) % n + n) % n
    }

    /// Per-slide framing: zoom in or out by up to ~13%, drifting across the frame along a
    /// random direction. Seeded by the slide number, so a photo moves differently each
    /// time it comes round.
    private func kenBurns(slide: Int, localTime: Double, seed: Int) -> simd_float4 {
        let s = UInt64(bitPattern: Int64(slide &+ seed &* 7919))
        func h(_ salt: UInt64) -> Double {
            var z = s &* 0x9E3779B97F4A7C15 &+ salt &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            z ^= z >> 31
            return Double(z >> 11) / Double(UInt64(1) << 53)
        }
        let p = min(max(localTime / (interval + fade), 0), 1)
        let zLo = 1.0 + 0.03 * motion, zHi = 1.0 + 0.16 * motion
        let zoom = h(1) < 0.5 ? zLo + (zHi - zLo) * p : zHi - (zHi - zLo) * p
        let a = h(2) * 2 * Double.pi
        let pan = (2 * p - 1) * 0.85 * motion
        return simd_float4(Float(zoom), Float(cos(a) * pan), Float(sin(a) * pan), 0)
    }

    // MARK: Decoding

    private func texture(_ i: Int, sync: Bool) -> MTLTexture? {
        lock.lock()
        if let t = cache[i] { lock.unlock(); return t }
        if failed.contains(i) || (!sync && pending.contains(i)) { lock.unlock(); return nil }
        if !sync { pending.insert(i) }
        lock.unlock()

        if sync {
            let t = decode(urls[i])
            lock.lock()
            if let t { cache[i] = t } else { failed.insert(i) }
            lock.unlock()
            return t
        }
        let url = urls[i]
        CollectionSource.queue.async { [weak self] in
            guard let self else { return }
            let t = self.decode(url)
            self.lock.lock()
            if let t { self.cache[i] = t } else { self.failed.insert(i) }
            self.pending.remove(i)
            self.lock.unlock()
        }
        return nil
    }

    /// Decode (EXIF-rotated, capped at `maxPixel`) and upload with mipmaps, so small
    /// previews and slow zooms minify cleanly.
    private func decode(_ url: URL) -> MTLTexture? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
              ] as CFDictionary)
        else { return nil }
        // Redraw into a known RGBA8 layout (ImageIO hands back BGRA/RGB/gray variants that
        // MTKTextureLoader doesn't always map faithfully), stored as raw sRGB values like
        // ImageSource, then build the mip chain on the GPU.
        let w = cg.width, h = cg.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let drawn: Bool = bytes.withUnsafeMutableBytes { buf in
            guard let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: w, height: h, mipmapped: true)
        d.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: d) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0, withBytes: bytes, bytesPerRow: w * 4)
        if let cmd = queue?.makeCommandBuffer(), let blit = cmd.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: tex)
            blit.endEncoding()
            cmd.commit()
            cmd.waitUntilCompleted()
        }
        return tex
    }
}
