//  drawcost.swift — what a style costs to DRAW: the layer tree through Core Animation's own Metal
//  renderer into an offscreen texture at 60 fps, on a real clock (--draw). CPU is this process's (shapes are
//  rasterised here, as WindowServer would), GPU is the time the frames' command buffers ran.

import AppKit
import Metal
import QuartzCore

func processCPU() -> Double {
    var u = rusage()
    getrusage(RUSAGE_SELF, &u)
    return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
}

/// Mean CPU and wall milliseconds a frame over `seconds` of the song from each of `starts`.
func drawCost(_ scene: LyricScene, size: CGSize, scale: CGFloat, starts: [Double], seconds: Double) -> (cpu: Double, wall: Double, worst: Double) {
    let device = MTLCreateSystemDefaultDevice()!, queue = device.makeCommandQueue()!
    let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(size.width * scale), height: Int(size.height * scale), mipmapped: false)
    d.usage = [.renderTarget, .shaderRead]; d.storageMode = .private
    let texture = device.makeTexture(descriptor: d)!
    let renderer = CARenderer(mtlTexture: texture, options: [kCARendererMetalCommandQueue: queue])
    let host = CALayer()
    host.frame = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
    host.backgroundColor = CGColor(gray: 0, alpha: 1)
    scene.root.anchorPoint = .zero; scene.root.position = .zero
    scene.root.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
    host.addSublayer(scene.root)
    renderer.layer = host
    renderer.bounds = host.frame
    var cpu = 0.0, wall = 0.0, worst = 0.0, n = 0
    for s in starts {
        for f in 0..<Int(seconds * 60) + 10 {
            let a = CACurrentMediaTime(), c = processCPU()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            scene.render(at: s + Double(f) / 60)
            CATransaction.commit()
            CATransaction.flush()
            renderer.beginFrame(atTime: CACurrentMediaTime(), timeStamp: nil)
            renderer.addUpdate(renderer.bounds)
            renderer.render()
            renderer.endFrame()
            // (its frames go down this queue: an empty buffer after them finishes when they have)
            let b = queue.makeCommandBuffer()!
            b.commit(); b.waitUntilCompleted()
            guard f >= 10 else { continue }
            let w = (CACurrentMediaTime() - a) * 1000
            cpu += (processCPU() - c) * 1000; wall += w; worst = max(worst, w); n += 1
        }
    }
    // A blank frame costs nothing: make sure there was something in the last one.
    let row = texture.width * 4, back = device.makeBuffer(length: row * texture.height, options: .storageModeShared)!
    let b = queue.makeCommandBuffer()!, blit = b.makeBlitCommandEncoder()!
    blit.copy(from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: MTLSize(width: texture.width, height: texture.height, depth: 1),
              to: back, destinationOffset: 0, destinationBytesPerRow: row, destinationBytesPerImage: row * texture.height)
    blit.endEncoding(); b.commit(); b.waitUntilCompleted()
    let p = back.contents().assumingMemoryBound(to: UInt8.self)
    if !(0..<texture.width * texture.height).contains(where: { p[$0 * 4 + 1] > 40 }) { print("BLANK: nothing was drawn, the numbers mean nothing") }
    return (cpu / Double(n), wall / Double(n), worst)
}
