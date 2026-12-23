//  RemoteStills.swift — the styles' pictures for NotchTune: a JPEG each, drawn in the background one at
//  a time, in the order they were asked for, by the gallery's own Thumbnailer. With no DotStudio window
//  open its memory is given back a few seconds after the last one.

import AppKit
import ImageIO
import UniformTypeIdentifiers

final class RemoteStills {
    private struct Wanted: Equatable {
        let style: String
        let client: Int
    }

    private weak var model: AppModel?
    private var waiting: [Wanted] = []
    private var drawing = false
    private var releaseWork: DispatchWorkItem?
    private let encodeQueue = DispatchQueue(label: "com.davidlam.DotStudio.remote.stills", qos: .userInitiated)

    /// A still is ready (or couldn't be drawn: no jpeg). Main thread.
    var onStill: (RemoteStill, Int) -> Void = { _, _ in }
    var stamp: (Preset) -> String = { _ in "" }
    /// Seconds without a request before the memory goes.
    var quiet = 4.0

    func attach(model: AppModel) { self.model = model }

    func want(_ styles: [String], for client: Int) {
        for s in styles {
            let w = Wanted(style: s, client: client)
            if !waiting.contains(w) { waiting.append(w) }
        }
        next()
    }

    /// It hung up: nobody wants the rest.
    func forget(client: Int) { waiting.removeAll { $0.client == client } }

    private func next() {
        guard !drawing, let model else { return }
        guard !waiting.isEmpty else { releaseSoon(); return }
        releaseWork?.cancel()
        releaseWork = nil
        let w = waiting.removeFirst()
        guard let preset = UUID(uuidString: w.style).flatMap(model.preset) else {
            onStill(RemoteStill(style: w.style, stamp: "", jpeg: nil), w.client)
            DispatchQueue.main.async { [weak self] in self?.next() }
            return
        }
        drawing = true
        let stamp = stamp(preset), source = model.library.source, music = model.library.musicSettings
        model.thumbnailerInBackground { [weak self] thumbnailer in
            // (It's held until the still is done, though the last window may close meanwhile.)
            thumbnailer.still(for: preset, source: source, music: music) { frame in
                _ = thumbnailer
                self?.encode(frame, stamp, w)
            }
        }
    }

    private func encode(_ frame: CGImage?, _ stamp: String, _ w: Wanted) {
        encodeQueue.async { [weak self] in
            let jpeg = frame.flatMap(Self.jpeg)?.base64EncodedString()
            DispatchQueue.main.async {
                guard let self else { return }
                self.drawing = false
                self.onStill(RemoteStill(style: w.style, stamp: stamp, jpeg: jpeg), w.client)
                self.next()
            }
        }
    }

    private func releaseSoon() {
        releaseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.releaseWork = nil
            // A window that's open is showing them (AppPresence lets them go when the last one closes).
            guard !AppPresence.shared.hasOpenWindow else { return }
            self?.model?.releaseThumbnails()
        }
        releaseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + quiet, execute: work)
    }

    /// sRGB, about 20–60 KB.
    static func jpeg(_ frame: CGImage) -> Data? {
        let data = NSMutableData()
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: frame.width, height: frame.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let out = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        ctx.draw(frame, in: CGRect(x: 0, y: 0, width: frame.width, height: frame.height))
        guard let flat = ctx.makeImage() else { return nil }
        CGImageDestinationAddImage(out, flat, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }
}
