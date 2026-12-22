//  MetalRendererThumbnails.swift — one-off frames, drawn offscreen and waited for: thumbnails, exports,
//  the desktop stills.

import CoreGraphics
import Metal
import QuartzCore

extension MetalRenderer {
    /// - musicBackdrop: Full Screen music's backdrop (a still of the screensaver while music
    ///   shows): Album Art draws the living art instead of the style; the veil draws the style
    ///   blurred and dimmed.
    /// - backdropAmount: how far it has eased in (tools render frames of the transition).
    func renderThumbnail(preset inPreset: Preset, source: SourceSpec, width: Int, height: Int, time: Float = 1.2,
                         sourceTexOverride: MTLTexture? = nil, musicBackdrop: MusicBackdrop = .none,
                         backdropAmount: Double = 1) -> CGImage? {
        let fmt: MTLPixelFormat = .bgra8Unorm
        var preset = inPreset
        let amount = musicBackdrop == .none ? 0 : min(max(backdropAmount, 0), 1)
        var artPreset: Preset?
        var artUp = false
        if let a = musicBackdrop.artPreset, amount > 0 {
            if amount >= 1 { preset = a; artUp = true }
            else { artPreset = a }
        }
        guard let cmd = queue.makeCommandBuffer() else { return nil }
        thumbnailing = true
        let thumbSize = CGSize(width: width, height: height)
        let styleSpan = makeFrameSpan(thumbSize, preset: preset)
        let artSpan = makeMusicFrameSpan(thumbSize)
        frameSpan = artUp ? artSpan : styleSpan
        defer { thumbnailing = false; frameSpan = nil }
        frameCustomHashes.removeAll(keepingCapacity: true)
        let pong = PingPong(device: device, size: thumbSize, format: fmt)

        // Final target must be CPU-readable.
        let fd = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: width, height: height, mipmapped: false)
        fd.usage = [.shaderRead, .renderTarget]
        fd.storageMode = .shared
        guard let outTex = device.makeTexture(descriptor: fd) else { return nil }

        let desc = MTLRenderPassDescriptor()
        desc.colorAttachments[0].texture = outTex
        desc.colorAttachments[0].loadAction = .clear
        desc.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 1)
        desc.colorAttachments[0].storeAction = .store

        // Load an image source synchronously; video passes a poster frame via
        // sourceTexOverride (see Thumbnailer); gradient renders the fallback.
        var thumbTex: MTLTexture? = sourceTexOverride
        if thumbTex == nil, source.kind == .image, let name = source.mediaFilename {
            thumbTex = thumbImage(name)?.currentTexture()
        }
        // Slideshow: the frame at `time`, photos decoded on the spot.
        var slides: SlideFrame?
        if thumbTex == nil, source.kind == .collection, !preset.isScene {
            slides = thumbCollection(for: source, width: width, height: height)?.frame(at: Double(time), sync: true)
            thumbTex = slides?.texA
        }

        // Now Playing: the current artwork, settled (no cross-fade in a still).
        if preset.isMusicScene || artPreset != nil || preset.customUses("music") {
            prepareMusic(cmd, now: CACurrentMediaTime(), wall: clockOverride ?? Date(), fade: false)
        }

        let size = CGSize(width: width, height: height)
        if musicBackdrop == .black, amount >= 1 {
            // Black: nothing but the clear.
            if let enc = cmd.makeRenderCommandEncoder(descriptor: desc) { enc.endEncoding() }
        } else if amount > 0, artPreset != nil || musicBackdrop == .veil, veilAvailable {
            // The art first (it borrows the ping-pong textures), then the style, then the veil.
            var artTex: MTLTexture?
            if let art = artPreset {
                let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: fmt, width: width, height: height, mipmapped: false)
                d.usage = [.shaderRead, .renderTarget]
                d.storageMode = .private
                if let t = device.makeTexture(descriptor: d) {
                    frameSpan = artSpan
                    encodePasses(cmd, final: .texture(t), pong: pong, size: size,
                                 time: time, preset: art, source: SourceSpec(), sourceTex: nil)
                    frameSpan = styleSpan
                    artTex = t
                }
            }
            guard let out = pong.target(preset.effects.filter(\.enabled).count) else { return nil }
            encodePasses(cmd, final: .texture(out), pong: pong,
                         size: size, time: time, preset: preset, source: source, sourceTex: thumbTex, slides: slides)
            var pyramid: [MTLTexture] = []
            encodeVeil(cmd, style: out, final: .descriptor(desc), size: size, amount: amount, art: artTex,
                       span: artSpan, pyramid: &pyramid)
        } else {
            encodePasses(cmd, final: .descriptor(desc), pong: pong, size: size, time: time,
                         preset: preset, source: source, sourceTex: thumbTex, slides: slides)
        }
        watchCustomFaults(cmd)
        cmd.commit()
        cmd.waitUntilCompleted()
        // Only the film just drawn stays (and those on screen, where this renderer has a host).
        let shown = [preset, self.preset, outgoing?.preset].compactMap { $0?.customSceneIDs }
        customLink.keepFilms(Set(shown.joined()))
        return readBack(outTex)
    }

    /// A non-evicting slideshow for one-off renders, decoded at a size suited to `width`.
    private func thumbCollection(for source: SourceSpec, width: Int, height: Int) -> CollectionSource? {
        let long = max(width, height)
        let maxPixel = long <= 640 ? 1024 : long <= 1280 ? 1600 : 3200
        if let c = thumbCollections[maxPixel], c.filenames == (source.mediaFilenames ?? []) {
            c.update(source)
            return c
        }
        let c = CollectionSource(spec: source, store: store, device: device, live: false, maxPixel: maxPixel)
        thumbCollections[maxPixel] = c
        return c
    }

    private func thumbImage(_ name: String) -> ImageSource? {
        let url = DisplayStill.mediaURL(name, store: store)
        let modified = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate]) as? Date
        if let c = thumbImageCache, c.name == name, c.modified == modified { return c.source }
        thumbImageCache = nil                    // drop the old photo before decoding the next
        guard let s = ImageSource(url: url, device: device) else { return nil }
        thumbImageCache = (name, modified, s)
        return s
    }

    /// A finished, CPU-readable BGRA8 render target as a CGImage.
    func readBack(_ outTex: MTLTexture) -> CGImage? {
        let width = outTex.width, height = outTex.height
        let bytesPerRow = width * 4
        // The pixels in memory mapped for the image alone and unmapped with it. A full-screen
        // still is 33 MB or more: from malloc, the app kept that much after every one it freed.
        let length = bytesPerRow * height
        guard length > 0, let bytes = mmap(nil, length, PROT_READ | PROT_WRITE, MAP_ANON | MAP_PRIVATE, -1, 0),
              bytes != MAP_FAILED else { return nil }
        outTex.getBytes(bytes, bytesPerRow: bytesPerRow,
                        from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let cs = CGColorSpaceCreateDeviceRGB()
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        guard let provider = CGDataProvider(dataInfo: nil, data: bytes, size: length, releaseData: { _, p, n in
            munmap(UnsafeMutableRawPointer(mutating: p), n)
        }) else {
            munmap(bytes, length)
            return nil
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: cs, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}
