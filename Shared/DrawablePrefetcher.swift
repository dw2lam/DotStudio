//  DrawablePrefetcher.swift — a layer's next drawable, fetched off the thread that draws.

import Metal
import QuartzCore

/// Takes a layer's next drawable on a background queue, so the thread that draws never waits
/// in nextDrawable (which blocks until the layer has a drawable free — up to a second with
/// allowsNextDrawableTimeout). The drawing thread `take`s what was fetched since its last frame,
/// or nothing yet (it skips the frame), and asks for the next. One drawable at most is parked
/// here; with the layer's pool of 3 that leaves one on screen and one in flight. A parked
/// drawable of an old size (the drawable was resized since) is dropped, back to the pool.
final class DrawablePrefetcher {
    let layer: CAMetalLayer
    private let queue = DispatchQueue(label: "DotStudio drawables", qos: .userInteractive)
    private let lock = NSLock()
    private var parked: CAMetalDrawable?
    private var fetching = false

    init(layer: CAMetalLayer) { self.layer = layer }

    /// The drawable fetched for the next frame if there is one of `size`; `refill` asks for the
    /// next one at once (unless a fetch is already under way).
    func take(size: CGSize, refill: Bool) -> CAMetalDrawable? {
        lock.lock()
        var d = parked
        parked = nil
        let start = refill && !fetching
        if start { fetching = true }
        lock.unlock()
        if let t = d?.texture, t.width != Int(size.width) || t.height != Int(size.height) { d = nil }
        if start {
            queue.async { [weak self] in
                // (its own pool: a drawable, its IOSurface and texture never outlive the fetch)
                autoreleasepool {
                    guard let self else { return }
                    let next = self.layer.nextDrawable()
                    self.lock.lock()
                    self.parked = next
                    self.fetching = false
                    self.lock.unlock()
                }
            }
        }
        return d
    }
}
