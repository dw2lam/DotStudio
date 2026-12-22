//  tools/perf/main.swift — CPU / allocation / file-system / wake-up harness for the render loop.
//  Nothing is shown on screen: the renderer draws into a CAMetalLayer that's in no window, the
//  saver's view lives in a window that's never ordered in, and the wallpaper's render loop drives
//  an offscreen layer from a real display link. Everything reads a temp store (DOTSTUDIO_STORE_DIR)
//  and fixtures — never the user's library. Build + run with tools/perf/run.sh.
//
//  usage: perf <mode> [--fps 30,120] [--seconds 4] [--only name,…] [--size 3024x1964]
//  modes:
//    renderer   MetalRenderer.draw(to:) on the main thread, paced at each fps (the wallpaper's frame)
//    saver      DotSaverView.animateOneFrame at each fps (the screensaver's whole tick: polls, overlay)
//    wallpaper  WallpaperRenderLoop driving an offscreen layer from a display link (continuous, clock)
//    idle       WallpaperRenderLoop paused / covered / clock: wake-ups and CPU per second
//    multisaver several DotSaverViews (simulated 60 / 120 Hz displays) on one main thread, Bounce:
//               frame pacing, skips, judder, lockstep (DOTSTUDIO_SAVER_LEGACY=1: the 1.7.1 before)
//    spanready  the saver's renderer starting a span cold: frames wait for the span copies, never block
//    wallstill  the wallpaper's render loop: a colour display (per-display source) and black behind
//               music draw one frame, then nothing
//    desk       Settings › Displays on the saver: Bounce / colour / off / picture views — static
//               views hold (≤ 2 frames, then 0 fps), off draws nothing (PNGs in PERF_OUT)
//    deskmusic  music placed on one display, the others' backdrop / artwork / black / nothing:
//               seams of neighbouring slices agree, black holds
//    walldesk   the owner's three-display desk (3600x2338 + 2x 6016x3384 @120 Hz) on the wallpaper's
//               render loop: GPU ms per second and frames per display, each cost saving added in turn
//               (draw once for twins, soft hint, natural fps, pixel cap); PERF_REPS runs, median
//  Columns: call = CPU ms in the frame call on its own thread; main = the main thread's CPU per
//  frame including its run loop (CA commits, timers); proc = the whole process's CPU per frame
//  (Metal completion threads, decoders); allocs = malloc calls per frame on the frame's thread /
//  in the whole process; fs = stat-class calls and opens+reads per second under the store and
//  fixtures; wk = process wake-ups per second (interrupt + package idle).

import AppKit
import Metal
import QuartzCore
import ScreenSaver
import MetalKit

setvbuf(stdout, nil, _IOLBF, 0)
var args = Array(CommandLine.arguments.dropFirst())
guard let mode = args.first else { print("usage: perf renderer|saver|wallpaper|idle [...]"); exit(2) }
args.removeFirst()
var fpsList: [Double] = [30, 120]
var seconds = 4.0
var only: [String] = []
var W = 3024, H = 1964
/// --power ac|battery|lowpower: run the real power policy instead of --fps. Every saver mode (saver,
/// multisaver, desk, deskmusic, …) pins the saver's
/// power state (DOTSTUDIO_SAVER_FORCE) and paces frames at the interval it then asks for, at the
/// drawable it sizes. wallpaper: WallpaperBudget with default settings (Balanced, Quality Balanced =
/// 0.75 of --size, On Battery Efficient) picks fps and drawable; Low Power holds a still.
var power: String?
while !args.isEmpty {
    let a = args.removeFirst()
    switch a {
    case "--fps": fpsList = args.removeFirst().split(separator: ",").compactMap { Double($0) }
    case "--seconds": seconds = Double(args.removeFirst()) ?? seconds
    case "--only": only = args.removeFirst().lowercased().split(separator: ",").map(String.init)
    case "--size":
        let p = args.removeFirst().split(separator: "x").compactMap { Int($0) }
        if p.count == 2 { W = p[0]; H = p[1] }
    case "--power": power = args.removeFirst().lowercased()
    default: print("unknown \(a)"); exit(2)
    }
}

// Every mode that runs DotSaverViews (saver, multisaver, desk, deskmusic, …) — before any view.
// The wallpaper reads `power` itself (WallpaperBudget).
if let power, mode != "wallpaper" { setenv("DOTSTUDIO_SAVER_FORCE", power, 1) }

guard let storeDir = ProcessInfo.processInfo.environment["DOTSTUDIO_STORE_DIR"] else {
    print("set DOTSTUDIO_STORE_DIR to a temp dir"); exit(2)
}
let fixtures = ProcessInfo.processInfo.environment["PERF_FIXTURES"] ?? ""
if perf_hooks_install() == 0 { print("warning: no malloc_logger — allocation counts are 0") }
perf_hooks_watch(URL(fileURLWithPath: storeDir).resolvingSymlinksInPath().path)
perf_hooks_watch(storeDir)
if !fixtures.isEmpty { perf_hooks_watch(fixtures) }

_ = NSApplication.shared
NSApp.setActivationPolicy(.prohibited)

// MARK: Counters

func threadCPU() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }
func processCPU() -> Double {
    var r = rusage()
    getrusage(RUSAGE_SELF, &r)
    func s(_ t: timeval) -> Double { Double(t.tv_sec) + Double(t.tv_usec) / 1e6 }
    return s(r.ru_utime) + s(r.ru_stime)
}
func wakeups() -> UInt64 {
    var info = rusage_info_v4()
    let ok = withUnsafeMutablePointer(to: &info) { p in
        p.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0) }
    }
    return ok == 0 ? info.ri_interrupt_wkups + info.ri_pkg_idle_wkups : 0
}
/// CPU seconds of the thread named `name` (the wallpaper's render thread).
func namedThreadCPU(_ name: String) -> Double {
    var list: thread_act_array_t?
    var count: mach_msg_type_number_t = 0
    guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return 0 }
    defer {
        for i in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[i]) }
        vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)), vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
    }
    var total = 0.0
    for i in 0..<Int(count) {
        var info = thread_extended_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<thread_extended_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) { thread_info(list[i], thread_flavor_t(THREAD_EXTENDED_INFO), $0, &n) }
        }
        guard kr == KERN_SUCCESS else { continue }
        let tn = withUnsafeBytes(of: info.pth_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        if tn == name { total += Double(info.pth_user_time + info.pth_system_time) / 1e9 }
    }
    return total
}

struct Snap {
    let t = CACurrentMediaTime(), main = threadCPU(), proc = processCPU(), allocs = perf_allocs_total()
    let tallocs = perf_allocs_thread()
    let stats = perf_fs_stats(), opens = perf_fs_opens() + perf_fs_reads(), wk = wakeups()
}

struct Row {
    var name: String, fps: Double, frames: Int
    var call = 0.0, main = 0.0, proc = 0.0, callAllocs = 0.0, procAllocs = 0.0
    var stats = 0.0, opens = 0.0, wk = 0.0, extra = ""
}
func report(_ r: Row) {
    print(String(format: "%@ %4.0f fps %5d fr | call %6.3f ms  main %6.3f ms  proc %6.3f ms | allocs %7.1f / %7.1f | fs %5.1f stat/s %5.1f io/s | wk %6.1f/s %@",
                 r.name.padding(toLength: 24, withPad: " ", startingAt: 0), r.fps, r.frames, r.call, r.main, r.proc, r.callAllocs, r.procAllocs, r.stats, r.opens, r.wk, r.extra))
}

/// Spin the main run loop (CA commits, timers, dispatch to main) until `deadline`.
func runLoop(until deadline: CFTimeInterval) {
    while CACurrentMediaTime() < deadline {
        let d = Date(timeIntervalSinceNow: max(deadline - CACurrentMediaTime(), 0))
        _ = RunLoop.main.run(mode: .default, before: d)
    }
}

// MARK: Scenarios

let lib = DefaultPresets.makeLibrary()
let allPresets = lib.presets + DefaultPresets.coolPack() + SceneCatalog.presets + DefaultPresets.looks()
func preset(_ name: String) -> Preset {
    guard let p = allPresets.first(where: { $0.name == name }) else { print("no preset \(name)"); exit(1) }
    return p
}

struct Scenario {
    var name: String
    var preset: Preset
    var source = SourceSpec()
    var music: MusicSpec?
    var weather = false
}
func musicSpec(full: MusicSpec.Backdrop?) -> MusicSpec {
    var m = MusicSpec(cardCorner: full == nil ? .bottomLeft : nil, cardSize: .medium, fullBackdrop: full, fullLayout: .album)
    m.setDisplay(full != nil ? .fullScreen : .corner)
    return m
}
let store = SharedStore(role: .app)

/// A Custom Scene (CustomScenes.swift): the metal engine's first example package, installed into
/// the temp store — the saver compiles it at runtime (its first frame waits for the pipeline).
func customScenePreset() -> Preset? {
    guard let ex = CustomScenes.engines(store: store.baseDir).first(where: { $0.id == "metal" })?.exampleURLs.first,
          let id = try? CustomScenes.install(packageAt: ex, into: store.baseDir),
          let m = CustomScenes.manifest(id: id, store: store.baseDir) else { return nil }
    return .customScene(m)
}
let customPreset = customScenePreset()

var scenarios: [Scenario] = [
    Scenario(name: "Liquid Chrome", preset: preset("Liquid Chrome")),
    Scenario(name: "Currents", preset: preset("Currents")),
    Scenario(name: "Tidewater (live wx)", preset: preset("Tidewater"), weather: true),
    // the saver's cost cap (a smaller drawable under the rain) and stepped pacing (24 fps steps)
    Scenario(name: "Meadow (live wx)", preset: preset("Meadow"), weather: true),
    Scenario(name: "Bloom", preset: preset("Blue Bloom")),
    Scenario(name: "Penguin", preset: preset("Penguin")),
    Scenario(name: "Zen Garden", preset: preset("Zen Garden")),
    Scenario(name: "Flip Clock", preset: preset("Flip Clock")),
    Scenario(name: "Chronometer", preset: preset("Chronometer")),
    Scenario(name: "StandBy", preset: preset("StandBy")),
    Scenario(name: "Look: Film slideshow", preset: preset("Film"), source: .builtInPhotos),
    Scenario(name: "Music corner", preset: preset("Liquid Chrome"), music: musicSpec(full: nil)),
    Scenario(name: "Music full (veil)", preset: preset("Liquid Chrome"), music: musicSpec(full: .screensaver)),
    Scenario(name: "Music full (art)", preset: preset("Liquid Chrome"), music: musicSpec(full: .albumArt)),
] + (customPreset.map { [Scenario(name: "Custom Scene (\($0.name))", preset: $0)] } ?? [])
if !only.isEmpty { scenarios = scenarios.filter { s in only.contains { s.name.lowercased().contains($0) } } }
if customPreset == nil { print("warning: no Custom Scene example to install (Engines/ next to the binary?)") }

/// Live weather (rain, fetched now) for Tidewater, written where every WeatherFeed reads it.
func writeWeather() {
    var w = WeatherState()
    w.version = 1
    w.condition = .rain
    w.cloudCover = 1; w.precipitation = 0.55; w.windSpeed = 8; w.windGusts = 12; w.visibility = 6000
    w.fetchedAt = Date().timeIntervalSince1970
    if let d = try? JSONEncoder().encode(w) {
        try? d.write(to: store.baseDir.appendingPathComponent(WeatherState.fileName), options: .atomic)
    }
}
writeWeather()

/// The library the saver reads for a scenario: just its style, active.
func writeLibrary(_ s: Scenario) {
    var l = Library()
    l.presets = [s.preset]
    l.activeID = s.preset.id
    l.source = s.source
    l.music = s.music ?? { var m = MusicSpec(); m.setDisplay(.off); return m }()
    _ = store.save(l)
}

func musicSnapshot() -> MusicSnapshot {
    let f = MusicFeed(baseDir: store.baseDir)
    f.poll()
    return f.snapshot
}

// MARK: Allocation sites (PERF_TRACE=1)

let tracing = ProcessInfo.processInfo.environment["PERF_TRACE"] == "1"

/// The main thread's allocations inside the frame calls, grouped by the first frame in this
/// binary (the app code that asked) and the system function it went through.
func dumpTrace(frames: Int) {
    let n = Int(perf_trace_end())
    var counts: [String: Int] = [:]
    var names: Set<String> = []
    var keys: [(app: String, via: String)] = []
    let me = CommandLine.arguments[0]
    for i in 0..<n {
        let d = Int(perf_trace_depth(Int32(i)))
        var via = "?", app = "(no app frame)"
        for k in 2..<max(d, 2) {
            guard let pc = perf_trace_frame(Int32(i), Int32(k)) else { continue }
            var info = Dl_info()
            guard dladdr(pc, &info) != 0 else { continue }
            let file = info.dli_fname.map { String(cString: $0) } ?? ""
            let sym = info.dli_sname.map { String(cString: $0) } ?? "?"
            if file.hasSuffix("/perf") || file == me {
                app = sym; break
            }
            via = sym
        }
        names.insert(app); names.insert(via)
        keys.append((app, via))
    }
    // demangle in one go
    var demangled: [String: String] = [:]
    let list = Array(names)
    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
    p.arguments = ["swift-demangle", "--simplified"]
    let inPipe = Pipe(), outPipe = Pipe()
    p.standardInput = inPipe; p.standardOutput = outPipe
    try? p.run()
    inPipe.fileHandleForWriting.write(list.joined(separator: "\n").data(using: .utf8)!)
    try? inPipe.fileHandleForWriting.close()
    let out = String(decoding: outPipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    p.waitUntilExit()
    for (a, b) in zip(list, out.split(separator: "\n", omittingEmptySubsequences: false)) {
        demangled[a] = String(b.prefix(140))
    }
    for k in keys { counts["\(demangled[k.app] ?? k.app)\n        via \(demangled[k.via] ?? k.via)", default: 0] += 1 }
    print(String(format: "  allocation sites (main thread, %.1f per frame):", Double(n) / Double(max(frames, 1))))
    for (k, c) in counts.sorted(by: { $0.value > $1.value }).prefix(40) {
        print(String(format: "  %6.2f/fr  %@", Double(c) / Double(max(frames, 1)), k))
    }
}

// MARK: Renderer (the wallpaper's per-frame call, no loop)

func runRenderer(_ s: Scenario, fps: Double) -> Row {
    let layer = CAMetalLayer()
    guard let r = MetalRenderer(pixelFormat: .bgra8Unorm, store: store) else { print("no renderer"); exit(1) }
    layer.device = r.device
    layer.pixelFormat = .bgra8Unorm
    layer.framebufferOnly = true
    layer.maximumDrawableCount = 3
    layer.allowsNextDrawableTimeout = true
    layer.drawableSize = CGSize(width: W, height: H)
    if let m = s.music {
        let snap = musicSnapshot()
        r.setMusic(snap)
        let p = MusicPresentation.resolve(settings: m, music: snap, preset: s.preset)
        r.setMusicBackdrop(p.backdrop, animated: false)
    }
    r.apply(s.preset, source: s.source)
    // warm: pipelines, atlases, the first photos
    for _ in 0..<10 { r.draw(to: layer); runLoop(until: CACurrentMediaTime() + 0.03) }
    runLoop(until: CACurrentMediaTime() + 0.3)
    let frames = Int(fps * seconds)
    let dt = 1 / fps
    var call = 0.0, callAllocs: UInt64 = 0
    let a = Snap()
    var next = CACurrentMediaTime()
    if tracing { perf_trace_begin() }
    defer { if tracing { dumpTrace(frames: frames) } }
    for _ in 0..<frames {
        let c0 = threadCPU(), al0 = perf_allocs_thread()
        if tracing { perf_trace_begin_resume() }
        r.draw(to: layer)
        if tracing { perf_trace_pause() }
        call += threadCPU() - c0
        callAllocs += perf_allocs_thread() - al0
        next += dt
        runLoop(until: next)
    }
    let b = Snap()
    let n = Double(frames), span = b.t - a.t
    return Row(name: s.name, fps: fps, frames: frames, call: call / n * 1000, main: (b.main - a.main) / n * 1000,
               proc: (b.proc - a.proc) / n * 1000, callAllocs: Double(callAllocs) / n,
               procAllocs: Double(b.allocs - a.allocs) / n, stats: Double(b.stats - a.stats) / span,
               opens: Double(b.opens - a.opens) / span, wk: Double(b.wk - a.wk) / span)
}

// MARK: Saver (DotSaverView's whole tick)

func runSaver(_ s: Scenario, fps: Double) -> Row {
    writeLibrary(s)
    let pts = CGSize(width: CGFloat(W) / 2, height: CGFloat(H) / 2)
    let win = NSWindow(contentRect: NSRect(origin: .zero, size: pts), styleMask: [.borderless], backing: .buffered, defer: false)
    win.isReleasedWhenClosed = false
    // never ordered in: nothing reaches the screen
    guard let v = DotSaverView(frame: NSRect(origin: .zero, size: pts), isPreview: false) else { print("no saver"); exit(1) }
    win.contentView = v
    let warmUntil = CACurrentMediaTime() + 8
    var drawn = false
    while CACurrentMediaTime() < warmUntil {
        v.animateOneFrame()
        runLoop(until: CACurrentMediaTime() + 1 / 30)
        if !drawn, v.subviews.first?.alphaValue ?? 0 > 0 { drawn = true; break }
    }
    if !drawn, let mv = v.subviews.first as? MTKView {
        let l = mv.layer as? CAMetalLayer
        print("warning: the saver never drew — layer=\(String(describing: l)) ds=\(String(describing: l?.drawableSize)) mvds=\(mv.drawableSize) dev=\(String(describing: l?.device?.name)) fmt=\(String(describing: l?.pixelFormat.rawValue))")
    }
    for _ in 0..<15 { v.animateOneFrame(); runLoop(until: CACurrentMediaTime() + 1 / 30) }
    runLoop(until: CACurrentMediaTime() + 1.2)                     // let the overlay's fade settle
    // --power: the rate the saver asks the host for under that budget (and the drawable it sized).
    let fps = power != nil ? 1 / v.animationTimeInterval : fps
    let ds = (v.subviews.first as? MTKView)?.drawableSize ?? .zero
    let frames = Int(fps * seconds)
    let dt = 1 / fps
    var call = 0.0, callAllocs: UInt64 = 0
    let a = Snap()
    var next = CACurrentMediaTime()
    if tracing { perf_trace_begin() }
    for _ in 0..<frames {
        let c0 = threadCPU(), al0 = perf_allocs_thread()
        if tracing { perf_trace_begin_resume() }
        v.animateOneFrame()
        if tracing { perf_trace_pause() }
        call += threadCPU() - c0
        callAllocs += perf_allocs_thread() - al0
        next += dt
        runLoop(until: next)
    }
    let b = Snap()
    if tracing { dumpTrace(frames: frames) }
    v.removeFromSuperview()                       // detach → the saver tears its stack down
    win.contentView = nil
    runLoop(until: CACurrentMediaTime() + 0.2)
    let n = Double(frames), span = b.t - a.t
    return Row(name: s.name, fps: fps, frames: frames, call: call / n * 1000, main: (b.main - a.main) / n * 1000,
               proc: (b.proc - a.proc) / n * 1000, callAllocs: Double(callAllocs) / n,
               procAllocs: Double(b.allocs - a.allocs) / n, stats: Double(b.stats - a.stats) / span,
               opens: Double(b.opens - a.opens) / span, wk: Double(b.wk - a.wk) / span,
               extra: String(format: "[%.0fx%.0f]", ds.width, ds.height) + (drawn ? "" : " (never drew)"))
}

// MARK: Wallpaper loop

final class WallpaperRig {
    let loop: WallpaperRenderLoop
    let layer = CAMetalLayer()
    let id: CGDirectDisplayID
    let screen: NSScreen
    init(_ s: Scenario, drawable: CGSize = CGSize(width: W, height: H)) {
        screen = NSScreen.main!
        id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        loop = WallpaperRenderLoop(store: store)
        let device = WallpaperGPU.device(for: id)!
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.framebufferOnly = true
        layer.maximumDrawableCount = 3
        layer.allowsNextDrawableTimeout = true
        let link = screen.displayLink(target: WallpaperRenderLoop.linkTarget(loop, display: id),
                                      selector: WallpaperRenderLoop.linkSelector)
        loop.addDisplay(id, token: 1, layer: layer, link: link, device: device,
                        config: WallpaperSurfaceConfig(drawableSize: drawable,
                                                       refreshRate: Double(screen.maximumFramesPerSecond)))
        loop.setStyle(s.preset, source: s.source, location: nil)
    }
    func state(_ s: Scenario, fps: Double, canDraw: Bool = true, visible: Bool = true, still: Bool = false) {
        loop.update(WallpaperFrameState(canDraw: canDraw, visible: visible ? [id] : [],
                                        profile: WallpaperPacing.profile(for: s.preset, source: s.source),
                                        fps: fps, still: still), forceDraw: true)
    }
}

func measureLoop(_ rig: WallpaperRig, name: String, fps: Double, extra: String = "") -> Row {
    let a = Snap(), f0 = rig.loop.framesDrawnTotal, r0 = namedThreadCPU("DotStudio Wallpaper Render")
    runLoop(until: CACurrentMediaTime() + seconds)
    let b = Snap(), f1 = rig.loop.framesDrawnTotal, r1 = namedThreadCPU("DotStudio Wallpaper Render")
    let frames = f1 - f0
    let n = Double(max(frames, 1)), span = b.t - a.t
    // per frame when it draws; per second (as "frames" = 0) when idle
    let per = frames > 0 ? n : span
    return Row(name: name, fps: fps, frames: frames, call: (r1 - r0) / per * 1000, main: (b.main - a.main) / per * 1000,
               proc: (b.proc - a.proc) / per * 1000, callAllocs: .nan, procAllocs: Double(b.allocs - a.allocs) / per,
               stats: Double(b.stats - a.stats) / span, opens: Double(b.opens - a.opens) / span,
               wk: Double(b.wk - a.wk) / span, extra: extra + (frames > 0 ? "" : " (per SECOND, nothing drawn)"))
}

// MARK: Run

switch mode {
case "renderer":
    print("renderer: MetalRenderer.draw(to:) at \(W)x\(H)  [call = render thread CPU per frame]")
    for s in scenarios { for fps in fpsList { report(runRenderer(s, fps: fps)) } }
case "saver":
    print("saver: DotSaverView.animateOneFrame at \(W)x\(H) px  [call = the whole tick on the main thread]")
    for s in scenarios { for fps in fpsList { report(runSaver(s, fps: fps)) } }
    // The saver drew the Custom Scene with its own runtime-compiled pipeline, not the stand-in.
    if let c = customPreset, scenarios.contains(where: { $0.preset.id == c.id }), let id = c.effects.first?.custom?.id {
        let st = CustomSceneLink.shared(store: store.baseDir).status(id)
        print(st == .ready ? "saver: Custom Scene \(c.name): PASS — compiled at runtime and drawn by the saver"
                           : "saver: Custom Scene \(c.name): FAIL — \(st)")
        if st != .ready { exit(1) }
    }
case "wallpaper" where power != nil:
    // The controller's policy (WallpaperBudget) with default settings, on a --size native screen.
    var settings = WallpaperSettings()
    if let m = ProcessInfo.processInfo.environment["PERF_ON_BATTERY"].flatMap(WallpaperSettings.BatteryMode.init) {
        settings.batteryMode = m
    }
    var st = WallpaperPowerMonitor.State()
    st.onBattery = power == "battery"
    st.lowPowerMode = power == "lowpower"
    let ppp = settings.quality.pixelsPerPoint(backing: 2) / 2          // of native pixels
    print("wallpaper --power \(power!): WallpaperBudget, quality \(settings.quality.rawValue), on battery \(settings.batteryMode.rawValue), native \(W)x\(H)  [call = render thread CPU per frame]")
    for s in scenarios where s.music == nil {
        let profile = WallpaperPacing.profile(for: s.preset, source: s.source)
        let scale = ppp * WallpaperBudget.renderScale(settings, onBattery: st.onBattery, profile: profile)
        let ds = CGSize(width: (CGFloat(W) * scale).rounded(), height: (CGFloat(H) * scale).rounded())
        let fps = WallpaperBudget.fps(settings, presetFPS: s.preset.fps, onBattery: st.onBattery)
        let still = WallpaperBudget.stillReason(settings, st) != nil
        let rig = WallpaperRig(s, drawable: ds)
        rig.state(s, fps: fps, canDraw: true, still: still)   // Low Power: a held still (stillReason)
        runLoop(until: CACurrentMediaTime() + 1.0)
        report(measureLoop(rig, name: s.name, fps: fps, extra: String(format: "[%.0fx%.0f]", ds.width, ds.height)))
        rig.loop.removeAll()
        runLoop(until: CACurrentMediaTime() + 0.3)
    }
case "wallpaper":
    print("wallpaper: WallpaperRenderLoop + display link at \(W)x\(H)  [call = render thread CPU per frame]")
    for s in scenarios where s.music == nil {
        let rig = WallpaperRig(s)
        for fps in fpsList {
            rig.state(s, fps: fps)
            runLoop(until: CACurrentMediaTime() + 1.0)
            report(measureLoop(rig, name: s.name, fps: fps))
        }
        rig.loop.removeAll()
        runLoop(until: CACurrentMediaTime() + 0.3)
    }
case "saverpin":
    // The screensaver view finds its display and plays that display's own style
    // (Library.displayStyles): a view in a window on the main screen (never ordered in), its
    // display pinned to Flip Clock while the lineup is Liquid Chrome; then the pin is removed,
    // then a pin for another (unplugged) display only. Read back from the store's debug log.
    let fm = FileManager.default
    fm.createFile(atPath: store.baseDir.appendingPathComponent("debug.enabled").path, contents: Data())
    let logURL = store.baseDir.appendingPathComponent("debug.log")
    let screen = NSScreen.main!
    let key = DisplayIdentity.key(screen)!
    let chrome = preset("Liquid Chrome"), clock = preset("Flip Clock")
    func write(_ pins: [String: DisplayPin]?) {
        var l = Library()
        l.presets = [chrome, clock]
        l.activeID = chrome.id
        l.displayStyles = pins
        var m = MusicSpec(); m.setDisplay(.off); l.music = m
        _ = store.save(l)
    }
    write([key: DisplayPin(presetID: clock.id, name: screen.localizedName)])
    let win = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
    win.isReleasedWhenClosed = false
    // never ordered in: nothing reaches the screen
    guard let v = DotSaverView(frame: NSRect(origin: .zero, size: screen.frame.size), isPreview: false) else { exit(1) }
    win.contentView = v
    func frames(_ n: Int) { for _ in 0..<n { v.animateOneFrame(); runLoop(until: CACurrentMediaTime() + 1 / 30) } }
    func shown() -> [String] {
        ((try? String(contentsOf: logURL, encoding: .utf8)) ?? "").split(separator: "\n")
            .filter { $0.contains("] showing ") }.map { String($0.split(separator: "]").last ?? "") }
    }
    var fails = 0
    func expect(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "FAIL  ") + what); if !ok { fails += 1 } }
    print("saverpin: window.screen = \(win.screen?.localizedName ?? "nil"), key \(key)")
    frames(3)
    let first = shown()
    expect(first.last?.contains("Flip Clock") == true && first.last?.contains(key) == true,
           "pinned display plays its own style from the first frames: \(first)")
    expect(!first.contains { $0.contains("Liquid Chrome") },
           "never loads the shared style first (the first load waits for the screen)")
    // A view whose window never gets a screen still draws, after the short wait.
    let lost = DotSaverView(frame: NSRect(x: 0, y: 0, width: 320, height: 200), isPreview: false)!
    let before = shown().count
    for _ in 0..<3 { lost.animateOneFrame(); runLoop(until: CACurrentMediaTime() + 1 / 30) }
    expect(shown().count == before, "no window: nothing loaded")
    let lostWin = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 200), styleMask: [.borderless],
                           backing: .buffered, defer: false)
    lostWin.isReleasedWhenClosed = false
    lostWin.contentView = lost
    for _ in 0..<30 { lost.animateOneFrame(); runLoop(until: CACurrentMediaTime() + 1 / 30) }
    expect(shown().count > before, "a view in a window loads its style within the wait (\(shown().last ?? "-"))")
    lostWin.contentView = nil
    write(nil)
    frames(45)                                   // the 1 Hz reload
    expect(shown().last?.contains("Liquid Chrome") == true, "pin removed: back to the lineup (\(shown().last ?? "-"))")
    write(["00000000-0000-0000-0000-00000000DEAD": DisplayPin(presetID: clock.id, name: "Unplugged")])
    frames(45)
    expect(shown().last?.contains("Liquid Chrome") == true, "a pin for another display changes nothing here")
    var preview: DotSaverView? = DotSaverView(frame: NSRect(x: 0, y: 0, width: 300, height: 200), isPreview: true)
    write([key: DisplayPin(presetID: clock.id, name: screen.localizedName)])
    let pwin = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless],
                        backing: .buffered, defer: false, screen: screen)
    pwin.contentView = preview
    for _ in 0..<3 { preview?.animateOneFrame(); runLoop(until: CACurrentMediaTime() + 1 / 10) }
    expect(shown().last?.contains("Liquid Chrome") == true && shown().last?.contains("display -") == true,
           "the System Settings thumbnail shows the lineup, not a display's pin")
    preview = nil
    print(fails == 0 ? "saverpin: PASS" : "saverpin: \(fails) FAILED")
    exit(fails == 0 ? 0 : 1)
case "displays":
    // Two displays with styles of their own on one render loop (WallpaperRenderLoop.setStyles):
    // Liquid Chrome (motion, display-link paced) on one, Flip Clock (1 Hz ticks) on the other —
    // each paced by its own plan. Two offscreen layers on the main screen's link (the second
    // display ID is made up; nothing is shown). Then the motion display is covered: it stops,
    // the clock keeps ticking.
    let screen = NSScreen.main!
    let realID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    let a = realID, b = realID &+ 7777
    let loop = WallpaperRenderLoop(store: store)
    let device = WallpaperGPU.device(for: realID)!
    var layers: [CAMetalLayer] = []
    for id in [a, b] {
        let layer = CAMetalLayer()
        layer.device = device; layer.pixelFormat = .bgra8Unorm; layer.framebufferOnly = true
        layer.maximumDrawableCount = 3; layer.allowsNextDrawableTimeout = true
        layers.append(layer)
        let link = screen.displayLink(target: WallpaperRenderLoop.linkTarget(loop, display: id),
                                      selector: WallpaperRenderLoop.linkSelector)
        loop.addDisplay(id, token: UInt64(id), layer: layer, link: link, device: device,
                        config: WallpaperSurfaceConfig(drawableSize: CGSize(width: 1280, height: 800),
                                                       refreshRate: Double(screen.maximumFramesPerSecond)))
    }
    let chrome = preset("Liquid Chrome"), clock = preset("Flip Clock")
    loop.setStyles([a: chrome, b: clock], fallback: chrome, source: SourceSpec(), location: nil)
    func pace(_ p: Preset) -> WallpaperFrameState.Pacing {
        .init(profile: WallpaperPacing.profile(for: p, source: SourceSpec()), fps: 30, stepFPS: nil)
    }
    var fails = 0
    func measure(_ label: String, visible: Set<CGDirectDisplayID>, expectA: ClosedRange<Double>, expectB: ClosedRange<Double>) {
        loop.update(WallpaperFrameState(canDraw: true, visible: visible, still: false,
                                        displays: [a: pace(chrome), b: pace(clock)]), forceDraw: true)
        runLoop(until: CACurrentMediaTime() + 1.0)
        let a0 = loop.framesDrawnPerDisplay[a] ?? 0, b0 = loop.framesDrawnPerDisplay[b] ?? 0
        runLoop(until: CACurrentMediaTime() + seconds)
        let ra = Double((loop.framesDrawnPerDisplay[a] ?? 0) - a0) / seconds
        let rb = Double((loop.framesDrawnPerDisplay[b] ?? 0) - b0) / seconds
        let ok = expectA.contains(ra) && expectB.contains(rb)
        if !ok { fails += 1 }
        print(String(format: "%@ %@: Liquid Chrome %.1f fps, Flip Clock %.1f fps", ok ? "ok  " : "FAIL", label, ra, rb))
    }
    print("displays: two styles on one render loop, 1280x800 each, \(Int(seconds)) s per step")
    // A minute burst of the flip clock may fall in a window: allow it a few frames over 1/s.
    measure("both visible", visible: [a, b], expectA: 25...31, expectB: 0.5...8)
    measure("motion display covered", visible: [b], expectA: 0...0, expectB: 0.5...8)
    measure("clock display covered", visible: [a], expectA: 25...31, expectB: 0...0)
    loop.removeAll()
    runLoop(until: CACurrentMediaTime() + 0.3)
    print(fails == 0 ? "displays: PASS" : "displays: \(fails) FAILED")
    exit(fails == 0 ? 0 : 1)
case "walldesk":
    // The owner's desk on the live wallpaper's path: a 3600×2338 built-in (1800×1169 pt @2x) and two
    // identical 6016×3384 (3008×1692 pt @2x) displays at 120 Hz, one style on all three, Auto frame
    // rate under a 120 fps limit, Quality Full, plugged in (Frame Rate Mode Forced: the load
    // governor isn't simulated). Three offscreen layers on the main screen's display link (made-up
    // IDs; nothing is shown). The policy is the controller's: WallpaperBudget.fps / .drawable with
    // RenderScale. Each style runs once per configuration, cumulative — every cost saving off, then
    // twins (draw once), soft hint, natural frame rate, pixel cap — and reports GPU ms per second:
    // busy = the union of the command buffers' gpuStartTime…gpuEndTime spans (the GPU time this
    // process's frames held), sum = the spans added up (overlapping queues count twice — far over
    // 1000 when the GPU is saturated); anything else on the GPU stretches both, so compare medians
    // of PERF_REPS runs. And frames per display per second.
    let screen = NSScreen.main!
    let realID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    let desk: [(id: CGDirectDisplayID, points: CGSize, name: String)] = [
        (realID, CGSize(width: 1800, height: 1169), "built-in"),
        (realID &+ 7001, CGSize(width: 3008, height: 1692), "6K-a"),
        (realID &+ 7002, CGSize(width: 3008, height: 1692), "6K-b"),
    ]
    let device = WallpaperGPU.device(for: realID)!
    let reps = Int(ProcessInfo.processInfo.environment["PERF_REPS"] ?? "3") ?? 3
    // A display that's asleep fires no display link: a 120 Hz timer on the render thread stands in
    // (WallpaperRenderLoop.simulateVsync). PERF_VSYNC=link forces the real links.
    let simulated = CGDisplayIsAsleep(realID) != 0 || ProcessInfo.processInfo.environment["PERF_VSYNC"] == "sim"
    if simulated { print("walldesk: display asleep — simulated 120 Hz vsync on the render thread") }
    struct Config { var name: String; var twins = false, soft = false, natural = false, cap = false }
    let configs = [Config(name: "before (none)"),
                   Config(name: "+ draw once (twins)", twins: true),
                   Config(name: "+ soft hint", twins: true, soft: true),
                   Config(name: "+ natural fps", twins: true, soft: true, natural: true),
                   Config(name: "+ pixel cap (all)", twins: true, soft: true, natural: true, cap: true),
                   Config(name: "all but draw once", twins: false, soft: true, natural: true, cap: true)]
    var settings = WallpaperSettings()
    settings.quality = .full
    let deskScenarios = ["Currents", "Liquid Chrome", "Bounce"].map { name -> Scenario in
        var p = preset(name); p.fpsAuto = true
        return Scenario(name: name, preset: p)
    }.filter { s in only.isEmpty || only.contains { s.name.lowercased().contains($0) } }
    print("walldesk: 1800x1169pt + 2x 3008x1692pt @2x, 120 Hz, Quality Full, limit 120, AC, Auto fps; \(Int(seconds)) s x \(reps) runs (median)")
    for s in deskScenarios {
        for c in configs {
            setenv("DOTSTUDIO_WALLPAPER_NO_TWINS", c.twins ? "0" : "1", 1)
            let profile = WallpaperPacing.profile(for: s.preset, source: s.source)
            var presetFPS = s.preset.ownFPS
            if !c.natural { presetFPS = s.preset.fpsAuto ? 0 : s.preset.fps }
            let fps = WallpaperBudget.fps(settings, presetFPS: presetFPS, onBattery: false, universal: 120)
            var style = RenderScale.Style(s.preset, moving: profile == .motion, backdrop: false)
            if !c.soft { style.hint = 1 }
            if !c.cap { style.caps = false }
            var sizes: [CGDirectDisplayID: CGSize] = [:]
            var gpuRuns: [Double] = [], busyRuns: [Double] = [], frameRuns: [[CGDirectDisplayID: Double]] = []
            var groups = ""
            for _ in 0..<reps {
                let loop = WallpaperRenderLoop(store: store)
                var pacing: [CGDirectDisplayID: WallpaperFrameState.Pacing] = [:]
                for d in desk {
                    let layer = CAMetalLayer()
                    layer.device = device; layer.pixelFormat = .bgra8Unorm; layer.framebufferOnly = true
                    layer.maximumDrawableCount = 3; layer.allowsNextDrawableTimeout = true
                    layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
                    let ds = WallpaperBudget.drawable(points: d.points, backing: 2, quality: settings.quality, style: style).size
                    sizes[d.id] = ds
                    let link = screen.displayLink(target: WallpaperRenderLoop.linkTarget(loop, display: d.id),
                                                  selector: WallpaperRenderLoop.linkSelector)
                    loop.addDisplay(d.id, token: UInt64(d.id), layer: layer, link: link, device: device,
                                    config: WallpaperSurfaceConfig(drawableSize: ds, refreshRate: 120))
                    pacing[d.id] = .init(profile: profile, fps: fps, stepFPS: WallpaperPacing.steppedFPS(s.preset))
                }
                loop.setStyle(s.preset, source: s.source, location: nil)
                loop.update(WallpaperFrameState(canDraw: true, visible: Set(desk.map(\.id)), still: false, displays: pacing),
                            forceDraw: true)
                if simulated { loop.simulateVsync(hz: 120) }
                runLoop(until: CACurrentMediaTime() + 1.5)       // warm: pipelines, first frames, twins form
                _ = loop.takeGPUSeconds(); _ = MetalRenderer.perfTakeGPUBusy()
                let f0 = loop.framesDrawnPerDisplay, t0 = CACurrentMediaTime()
                runLoop(until: t0 + seconds)
                let gpu = loop.takeGPUSeconds().values.reduce(0, +)
                let busy = MetalRenderer.perfTakeGPUBusy()
                let span = CACurrentMediaTime() - t0
                let f1 = loop.framesDrawnPerDisplay
                gpuRuns.append(gpu / span * 1000)
                busyRuns.append(busy / span * 1000)
                frameRuns.append(Dictionary(uniqueKeysWithValues: desk.map { ($0.id, Double((f1[$0.id] ?? 0) - (f0[$0.id] ?? 0)) / span) }))
                let leaders = loop.twinLeaders()
                groups = leaders.isEmpty ? "" : " twins " + leaders.map { l in
                    "\(desk.first { $0.id == l.key }!.name)→\(desk.first { $0.id == l.value }!.name)" }.sorted().joined(separator: ",")
                loop.removeAll()
                runLoop(until: CACurrentMediaTime() + 0.4)
            }
            func median(_ v: [Double]) -> Double { let s = v.sorted(); return s[s.count / 2] }
            let per = desk.map { d in
                String(format: "%@ %.0fx%.0f %.0f fps", d.name, sizes[d.id]!.width, sizes[d.id]!.height,
                       median(frameRuns.map { $0[d.id] ?? 0 }))
            }.joined(separator: " | ")
            print(String(format: "%@ %@ GPU busy %5.1f ms/s [%@] sum %6.1f ms/s | %@%@", s.name.padding(toLength: 14, withPad: " ", startingAt: 0),
                         c.name.padding(toLength: 20, withPad: " ", startingAt: 0), median(busyRuns),
                         busyRuns.map { String(format: "%.0f", $0) }.joined(separator: " "), median(gpuRuns), per, groups))
        }
    }
    unsetenv("DOTSTUDIO_WALLPAPER_NO_TWINS")
case "wallstill":
    // The live wallpaper's render loop with a display whose wallpaper is a colour (Settings ›
    // Displays: WallpaperRenderLoop.setStyles' per-display source) and one that goes black behind
    // music (MusicBackdrop.black): each draws its one forced frame and then nothing — the plan for a
    // `.still` profile runs no display link and no timer. Counts only (offscreen layers, no link
    // needs to fire: works with the display asleep).
    let screen = NSScreen.main!
    let realID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
    let a = realID, b = realID &+ 7777
    let loop = WallpaperRenderLoop(store: store)
    let device = WallpaperGPU.device(for: realID)!
    for id in [a, b] {
        let layer = CAMetalLayer()
        layer.device = device; layer.pixelFormat = .bgra8Unorm; layer.framebufferOnly = true
        layer.maximumDrawableCount = 3; layer.allowsNextDrawableTimeout = true
        let link = screen.displayLink(target: WallpaperRenderLoop.linkTarget(loop, display: id),
                                      selector: WallpaperRenderLoop.linkSelector)
        loop.addDisplay(id, token: UInt64(id), layer: layer, link: link, device: device,
                        config: WallpaperSurfaceConfig(drawableSize: CGSize(width: 1280, height: 800), refreshRate: 60))
    }
    var fails = 0
    func expect(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "FAIL  ") + what); if !ok { fails += 1 } }
    let clock = preset("Flip Clock")
    guard let colour = DisplayStill.play(.color("#3366cc"), store: store) else { exit(1) }
    loop.setStyles([a: clock, b: colour.preset], fallback: clock, source: SourceSpec(), sources: [b: colour.source], location: nil)
    let profA = WallpaperPacing.profile(for: clock, source: SourceSpec())
    let profB = WallpaperPacing.profile(for: colour.preset, source: colour.source)
    expect(profB == .still, "the colour display's profile is .still (\(profB))")
    func state(_ pb: WallpaperPacing.Profile) -> WallpaperFrameState {
        WallpaperFrameState(canDraw: true, visible: [a, b], still: false,
                            displays: [a: .init(profile: profA, fps: 30), b: .init(profile: pb, fps: 30)])
    }
    func counts() -> (Int, Int) { (loop.framesDrawnPerDisplay[a] ?? 0, loop.framesDrawnPerDisplay[b] ?? 0) }
    loop.update(state(profB), forceDraw: true)
    runLoop(until: CACurrentMediaTime() + 1.0)
    let first = counts()
    runLoop(until: CACurrentMediaTime() + seconds)
    let after = counts()
    expect(first.1 == 1 && after.1 == 1, "colour: one frame (\(first.1)), then none in \(Int(seconds)) s (\(after.1 - first.1))")
    expect(after.0 > first.0, "the clock beside it keeps ticking (\(after.0 - first.0) frames in \(Int(seconds)) s)")
    // Music placement: the colour display goes black behind music — one frame (settled: the end state), then held.
    loop.setMusicBackdrops([b: .black], fallback: .none, animated: true)
    loop.update(state(.still), forceDraw: true)
    runLoop(until: CACurrentMediaTime() + 1.0)
    let black = counts()
    runLoop(until: CACurrentMediaTime() + seconds)
    expect(black.1 == after.1 + 1 && counts().1 == black.1, "black behind music: one frame, then none")
    // …and the backdrop slice: a music span with the Album Art backdrop moves (display-link paced).
    loop.setMusicSpans([b: SpanSlice(rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1), music: CGRect(x: 0, y: 0, width: 0.5, height: 1))])
    loop.setMusicBackdrops([b: .albumArt(.album)], fallback: .none, animated: false)
    loop.update(state(.motion), forceDraw: true)
    runLoop(until: CACurrentMediaTime() + 1.5)
    expect(counts().1 > black.1, "a backdrop slice draws (forced frame; display-link frames need an awake display)")
    // A Custom Scene picked while the wallpaper holds: its one frame comes before its pipeline is
    // built (a new source each run: never one the system has compiled before), so it is drawn again
    // when that's there, and then left alone.
    let pack = store.baseDir.appendingPathComponent("held-package"), stamp = UUID().uuidString.lowercased()
    try! FileManager.default.createDirectory(at: pack, withIntermediateDirectories: true)
    let held = "held-" + stamp.prefix(8)
    try! JSONSerialization.data(withJSONObject: ["format": 1, "id": held, "name": "Held", "engine": ["id": "metal"], "entry": "scene.metal"])
        .write(to: pack.appendingPathComponent("scene.json"))
    try! Data("// \(stamp)\nfloat4 dsScene(float2 uv, DSContext ctx) { return float4(uv, 0.5, 1.0); }\n".utf8)
        .write(to: pack.appendingPathComponent("scene.metal"))
    var scene = EffectInstance(.custom)
    scene.custom = CustomSceneRef(id: try! CustomScenes.install(packageAt: pack, into: store.baseDir))
    let custom = Preset(name: "Held", effects: [scene])
    loop.setMusicSpans([:])
    loop.setMusicBackdrops([:], fallback: .none, animated: false)
    loop.setStyles([a: clock, b: custom], fallback: clock, source: SourceSpec(), location: nil)
    let before = counts().1
    loop.update(WallpaperFrameState(canDraw: true, visible: [b], still: true, displays: [a: .init(profile: profA, fps: 30), b: .init(profile: .motion, fps: 30)]),
                forceDraw: true)
    runLoop(until: CACurrentMediaTime() + 4)
    let built = counts().1
    runLoop(until: CACurrentMediaTime() + seconds)
    expect(built >= before + 2 && counts().1 == built, "a custom scene picked during a hold: drawn again once built (\(built - before) frames), then none")
    loop.removeAll()
    runLoop(until: CACurrentMediaTime() + 0.3)
    print(fails == 0 ? "wallstill: PASS" : "wallstill: \(fails) FAILED")
    exit(fails == 0 ? 0 : 1)
case "multisaver":
    // The screensaver with two (or more) displays: one DotSaverView per display, all driven on the
    // main thread by their own host-style timers (NSTimer at each view's animationTimeInterval,
    // re-armed when it changes — what legacyScreenSaver does), playing Bounce (Auto fps). Each
    // view is told its display's refresh (perfRefresh), so a 60 Hz and a 120 Hz display share one
    // thread with nothing on screen. DOTSTUDIO_SAVER_LEGACY=1 runs 1.7.1's pacing for the before.
    // Per view: the rate asked of the host, frames drawn / skipped, the interval between drawn
    // frames, the longest tick on the shared thread, how far each frame's scene-time step is off
    // a whole number of frame intervals (judder), and how many of its frame times the other view
    // drew too (lockstep: the same t at the same frame, on the wall-clock time base).
    let legacy = ProcessInfo.processInfo.environment["DOTSTUDIO_SAVER_LEGACY"] == "1"
    print("multisaver: \(legacy ? "BEFORE (1.7.1 pacing)" : "AFTER") — Bounce (Auto), views of \(W / 2)x\(H / 2) pt at 2x, \(Int(seconds)) s each, all on the main thread")
    var bounce = preset("Bounce")
    bounce.fpsAuto = true
    final class Host: NSObject {
        let view: DotSaverView
        var timer: Timer?
        init(_ v: DotSaverView) { view = v }
        func arm() {
            timer?.invalidate()
            let t = Timer(timeInterval: view.animationTimeInterval, target: self, selector: #selector(fire), userInfo: nil, repeats: true)
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        @objc func fire() {
            let iv = view.animationTimeInterval
            view.animateOneFrame()
            if view.animationTimeInterval != iv { arm() }
        }
    }
    func runPair(_ label: String, refresh: [Double], wallClock: Bool) {
        var l = Library()
        l.presets = [bounce]
        l.activeID = bounce.id
        l.music = { var m = MusicSpec(); m.setDisplay(.off); return m }()
        l.syncTimeBase = wallClock
        _ = store.save(l)
        let pts = CGSize(width: CGFloat(W) / 2, height: CGFloat(H) / 2)
        var hosts: [Host] = []
        var wins: [NSWindow] = []
        for r in refresh {
            let win = NSWindow(contentRect: NSRect(origin: .zero, size: pts), styleMask: [.borderless], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            guard let v = DotSaverView(frame: NSRect(origin: .zero, size: pts), isPreview: false) else { print("no saver"); exit(1) }
            v.perfRefresh = r
            win.contentView = v
            wins.append(win)
            hosts.append(Host(v))
        }
        // warm up: pipelines, the logo; then the rate each asks for settles (reload ~1 Hz)
        for h in hosts { h.arm() }
        runLoop(until: CACurrentMediaTime() + 3)
        for h in hosts { h.view.perfTicks.removeAll(); h.view.perfRenderer?.perfDrawableWait = 0; h.view.perfRenderer?.perfDrawableWaitMax = 0}
        let skipped0 = hosts.map(\.view.perfSkipped)
        runLoop(until: CACurrentMediaTime() + seconds)
        for h in hosts { h.timer?.invalidate() }
        let ticks = hosts.map(\.view.perfTicks)
        print("  \(label) [\(wallClock ? "wall-clock" : "instance") time base]")
        for (i, h) in hosts.enumerated() {
            let v = h.view, tk = ticks[i]
            let iv = v.animationTimeInterval
            let drawn = tk.filter(\.drawn)
            var ivs: [Double] = [], errs: [Double] = []
            for (a, b) in zip(drawn, drawn.dropFirst()) {
                ivs.append(b.at - a.at)
                let dt = b.t - a.t
                errs.append(abs(dt - iv * max(1, (dt / iv).rounded())))
            }
            let mean = ivs.isEmpty ? 0 : ivs.reduce(0, +) / Double(ivs.count)
            let rms = errs.isEmpty ? 0 : (errs.map { $0 * $0 }.reduce(0, +) / Double(errs.count)).squareRoot()
            var line = String(format: "    view %d @ %3.0f Hz: asks %5.1f fps | ticks %4d drawn %4d skipped %3d | drawn interval mean %6.2f max %6.2f ms | tick mean %5.2f max %6.2f ms | t-step error rms %5.2f max %5.2f ms",
                              i + 1, refresh[i], 1 / iv, tk.count, drawn.count, v.perfSkipped - skipped0[i],
                              mean * 1000, (ivs.max() ?? 0) * 1000,
                              tk.isEmpty ? 0 : tk.map(\.call).reduce(0, +) / Double(tk.count) * 1000,
                              (tk.map(\.call).max() ?? 0) * 1000, rms * 1000, (errs.max() ?? 0) * 1000)
            if let r = v.perfRenderer {
                line += String(format: " | drawable wait mean %.2f max %.2f ms", r.perfDrawableWait / Double(max(tk.count, 1)) * 1000, r.perfDrawableWaitMax * 1000)
            }
            if wallClock, hosts.count > 1 {
                let other = ticks[(i + 1) % hosts.count].filter(\.drawn).map(\.t).sorted()
                func has(_ t: Double) -> Bool {
                    var lo = 0, hi = other.count
                    while lo < hi { let m = (lo + hi) / 2; if other[m] < t - 0.0003 { lo = m + 1 } else { hi = m } }
                    return lo < other.count && abs(other[lo] - t) <= 0.0003
                }
                // only the overlap of the two runs
                let lo = max(drawn.first?.t ?? 0, other.first ?? 0) + 0.05, hi = min(drawn.last?.t ?? 0, other.last ?? 0) - 0.05
                let mine = drawn.map(\.t).filter { $0 >= lo && $0 <= hi }
                let shared = mine.filter(has).count
                line += String(format: " | same t as view %d: %d/%d", (i + 1) % hosts.count + 1, shared, mine.count)
            }
            print(line)
        }
        for h in hosts { h.view.removeFromSuperview() }
        for w in wins { w.contentView = nil }
        runLoop(until: CACurrentMediaTime() + 0.3)
    }
    runPair("60 Hz + 120 Hz", refresh: [60, 120], wallClock: false)
    runPair("60 Hz + 120 Hz", refresh: [60, 120], wallClock: true)
    runPair("60 Hz + 60 Hz", refresh: [60, 60], wallClock: true)
    runPair("60 + 60 + 120 Hz", refresh: [60, 60, 120], wallClock: false)
    print("  screens snapshots built: \(SaverScreens.builds) (the connected-display cache, shared by every view)")
case "spanready":
    // The saver's renderer (fastStart: never waits on a compile) starting a span with nothing
    // built: its spanned frames must wait for the span copies (framePipelinesReady), holding the
    // last frame, never compiling one on the drawing thread. Draws Bounce at 60 fps into an
    // offscreen layer, then spans it (the right half) and times every draw call.
    guard let r = MetalRenderer(pixelFormat: .bgra8Unorm, store: store, pipelines: .fastStart),
          let fx = FXPipelines.shared(device: r.device, format: .bgra8Unorm, makeLibrary: { nil }, loadArchive: { _ in nil })
    else { print("spanready: no renderer"); exit(1) }
    let layer = CAMetalLayer()
    layer.device = r.device; layer.pixelFormat = .bgra8Unorm; layer.framebufferOnly = true
    layer.maximumDrawableCount = 3
    layer.drawableSize = CGSize(width: 1280, height: 800)
    r.apply(preset("Bounce"), source: SourceSpec())
    var fails = 0
    func expect(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "FAIL  ") + what); if !ok { fails += 1 } }
    var t0 = CACurrentMediaTime()
    while !r.hasDrawnFrame, CACurrentMediaTime() - t0 < 20 {
        r.draw(to: layer, presentAt: CACurrentMediaTime(), waits: false); runLoop(until: CACurrentMediaTime() + 1 / 60)
    }
    expect(r.hasDrawnFrame, String(format: "first frame per display after %.2f s", CACurrentMediaTime() - t0))
    let fn = ScenePipelines.functionName(EffectKind.bounce.shaderID)!
    expect(fx.spanState(of: fn) != .ready, "\(fn)_span not built before the span starts")
    r.span = SpanSlice(rect: CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
    var held = 0, drawnSpanned = 0, longest = 0.0
    t0 = CACurrentMediaTime()
    let skipped0 = r.skippedFrames
    while drawnSpanned < 30, CACurrentMediaTime() - t0 < 30 {
        let c0 = CACurrentMediaTime()
        let ok = r.draw(to: layer, presentAt: c0, waits: false)
        longest = max(longest, CACurrentMediaTime() - c0)
        if ok { drawnSpanned += 1 } else if drawnSpanned == 0 { held += 1 }
        runLoop(until: c0 + 1 / 60)
    }
    expect(drawnSpanned == 30, "spanned frames drawn once the copy was built (held \(held) frames, \(r.skippedFrames - skipped0) skipped in all)")
    expect(fx.spanState(of: fn) == .ready, "\(fn)_span built in the background")
    expect(longest < 0.012, String(format: "no draw call waited on a compile (longest %.2f ms)", longest * 1000))
    print(fails == 0 ? "spanready: PASS" : "spanready: \(fails) FAILED")
    exit(fails == 0 ? 0 : 1)
case "desk", "deskmusic":
    // Settings › Displays on the screensaver (one DotSaverView per made-up display, all on the
    // main thread, host-style timers, nothing on screen; SaverScreens.perfOverride is the desk,
    // perfDisplayKey each view's display):
    //   desk       A plays Bounce, B a colour, C off, D a built-in photo (fit) — then D switches
    //              to a picture in media/ (fill): static views draw ≤ 2 frames then 0 fps (the
    //              host asks 1 tick a second), off draws nothing; PNGs of each from its renderer.
    //   deskmusic  music (a fake music.json, Full Screen / Album Art) placed on A; the others
    //              show its backdrop, the album art, or black — slices agree at the seams (edge
    //              columns of neighbouring offscreen renders, on one wall-clock instant).
    // PNGs go to PERF_OUT (default $TMPDIR/dotstudio-perf-desk).
    let outDir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["PERF_OUT"]
                     ?? (NSTemporaryDirectory() + "dotstudio-perf-desk"), isDirectory: true)
    try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
    var fails = 0
    func expect(_ ok: Bool, _ what: String) { print((ok ? "ok    " : "FAIL  ") + what); if !ok { fails += 1 } }
    let keys = ["DESK-A", "DESK-B", "DESK-C", "DESK-D"]
    let pts = CGSize(width: 640, height: 400)
    let deskDisplays = keys.indices.map { i in
        SpanDisplay(key: keys[i], frame: CGRect(x: CGFloat(i) * pts.width, y: 0, width: pts.width, height: pts.height),
                    pixels: CGSize(width: pts.width * 2, height: pts.height * 2), scale: 2, isMain: i == 0, name: "Desk \(i)")
    }
    var bounce = preset("Bounce")
    bounce.fpsAuto = true
    let musicOff: MusicSpec = { var m = MusicSpec(); m.setDisplay(.off); return m }()
    /// A desk of the first `n` displays: Each its own, `own` content per display, music placed.
    func deskLibrary(_ n: Int, music: MusicSpec?, placement: MusicPlacement?, own: [String: DisplayContent],
                     span: SpanGroup? = nil, keys ks: [String]? = nil) -> Library {
        let dk = ks ?? keys
        var l = Library()
        l.presets = [bounce]
        l.activeID = bounce.id
        l.music = music ?? musicOff
        var pins: [String: DisplayPin] = [:]
        let conn = (0..<n).map { DisplaySetups.Connected(dk[$0], "Desk \($0)", builtIn: $0 == 0) }
        _ = DisplaySetups.sync(&l, wallpaperPins: &pins, connected: conn)
        DisplaySetups.edit(&l, wallpaperPins: &pins, connected: conn) {
            $0.mode = .custom; $0.music = placement
            if let span { $0.spans = [span] }
        }
        for (k, v) in own.sorted(by: { $0.key < $1.key }) {
            DisplaySetups.editDisplay(&l, wallpaperPins: &pins, connected: conn, key: k) { $0.screensaver = v }
        }
        return l
    }
    final class Host: NSObject {
        let view: DotSaverView
        var timer: Timer?
        init(_ v: DotSaverView) { view = v }
        func arm() {
            timer?.invalidate()
            let t = Timer(timeInterval: view.animationTimeInterval, target: self, selector: #selector(fire), userInfo: nil, repeats: true)
            RunLoop.main.add(t, forMode: .common)
            timer = t
        }
        @objc func fire() {
            let iv = view.animationTimeInterval
            view.animateOneFrame()
            if view.animationTimeInterval != iv { arm() }
        }
    }
    var wins: [NSWindow] = []
    func makeViews(_ n: Int, refresh: [Double], desk: [SpanDisplay]? = nil, sizes: [CGSize]? = nil) -> [Host] {
        let ds = desk ?? Array(deskDisplays.prefix(n))
        SaverScreens.perfOverride = SaverScreens.snapshot(keys: [:], displays: ds)
        return (0..<n).map { i in
            let sz = sizes?[i] ?? pts
            let win = NSWindow(contentRect: NSRect(origin: .zero, size: sz), styleMask: [.borderless], backing: .buffered, defer: false)
            win.isReleasedWhenClosed = false
            let v = DotSaverView(frame: NSRect(origin: .zero, size: sz), isPreview: false)!
            v.perfRefresh = refresh[i % refresh.count]
            v.perfDisplayKey = ds[i].key
            win.contentView = v
            wins.append(win)
            return Host(v)
        }
    }
    struct Measured { var asks: Double; var ticks: Int; var drawn: Int; var tickMax: Double; var tickMean: Double }
    /// Run every view for `seconds` (after the warm-up) and report each.
    func measure(_ hosts: [Host], label: String, warm: Double = 3) -> [Measured] {
        runLoop(until: CACurrentMediaTime() + warm)
        for h in hosts { h.view.perfTicks.removeAll() }
        runLoop(until: CACurrentMediaTime() + seconds)
        print("  \(label)")
        return hosts.enumerated().map { i, h in
            let v = h.view, tk = v.perfTicks
            let m = Measured(asks: 1 / v.animationTimeInterval, ticks: tk.count, drawn: tk.filter(\.drawn).count,
                             tickMax: (tk.map(\.call).max() ?? 0) * 1000,
                             tickMean: tk.isEmpty ? 0 : tk.map(\.call).reduce(0, +) / Double(tk.count) * 1000)
            print(String(format: "    %@ @ %3.0f Hz (%@): asks %5.1f fps | ticks %4d drawn %4d (%.1f fps) | tick mean %.2f max %.2f ms | holding %@ | role %@",
                         keys[i], v.perfRefresh ?? 0, "\(v.perfContent)", m.asks, m.ticks, m.drawn, Double(m.drawn) / seconds,
                         m.tickMean, m.tickMax, v.perfHolding ? "yes" : "no", String("\(v.perfMusicRole)".prefix(40)) as NSString))
            return m
        }
    }
    func stop(_ hosts: [Host]) { for h in hosts { h.timer?.invalidate() } }
    func teardown(_ hosts: [Host]) {
        for h in hosts { h.view.removeFromSuperview() }
        for w in wins { w.contentView = nil }
        wins.removeAll()
        runLoop(until: CACurrentMediaTime() + 0.3)
    }
    /// An offscreen frame of a view's renderer (its live path: style, source, backdrop, music span)
    /// at one wall-clock instant, written as a PNG.
    let epoch = (Date().timeIntervalSince1970 / 3600).rounded(.down) * 3600 + 1234.5
    func still(_ h: Host, _ name: String, w: Int = 640, h ht: Int = 400) -> CGImage? {
        guard let r = h.view.perfRenderer else { return nil }
        r.timeBaseEpochOverride = epoch          // (the wall clock stays real: the fake song plays now)
        guard let img = r.renderFrame(width: w, height: ht, settled: true) else { return nil }
        let url = outDir.appendingPathComponent(name + ".png")
        if let d = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) {
            CGImageDestinationAddImage(d, img, nil)
            CGImageDestinationFinalize(d)
        }
        return img
    }
    func rgba(_ img: CGImage) -> [UInt8] {
        var px = [UInt8](repeating: 0, count: img.width * img.height * 4)
        let ctx = CGContext(data: &px, width: img.width, height: img.height, bitsPerComponent: 8, bytesPerRow: img.width * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: img.width, height: img.height))
        return px
    }
    func pixel(_ img: CGImage, _ x: Int, _ y: Int) -> (Int, Int, Int) {
        let p = rgba(img), i = (y * img.width + x) * 4
        return (Int(p[i]), Int(p[i + 1]), Int(p[i + 2]))
    }
    /// Mean |difference| (0…255) between column `xa` of `a` and column `xb` of `b`.
    func columnDiff(_ a: CGImage, _ xa: Int, _ b: CGImage, _ xb: Int) -> Double {
        let pa = rgba(a), pb = rgba(b)
        var sum = 0.0
        for y in 0..<min(a.height, b.height) {
            for c in 0..<3 { sum += abs(Double(pa[(y * a.width + xa) * 4 + c]) - Double(pb[(y * b.width + xb) * 4 + c])) }
        }
        return sum / Double(min(a.height, b.height) * 3)
    }
    /// The seam between two neighbouring slices against the picture's own column-to-column change.
    func seam(_ a: CGImage, _ b: CGImage, _ label: String) {
        let across = columnDiff(a, a.width - 1, b, 0)
        let inner = max(columnDiff(a, a.width - 2, a, a.width - 1), columnDiff(b, 0, b, 1))
        let mean = { (img: CGImage) -> Double in let p = rgba(img); return Double(p.enumerated().filter { $0.offset % 4 != 3 }.map { Int($0.element) }.reduce(0, +)) / Double(img.width * img.height * 3) }
        expect(across <= max(inner * 3, 1.5) && mean(a) > 4 && mean(b) > 4,
               String(format: "%@ seam: %.2f levels across vs %.2f within (mean %.0f | %.0f)", label, across, inner, mean(a), mean(b)))
    }
    /// #9 on the saver: (a) a span group + music placed on ONE display (others keep playing):
    /// music shows on that display only — its own foreground and its own backdrop, no slices on
    /// the others; music on every display (the default) with the same span is today's span music;
    /// (b) the owner's desk of mixed sizes: the foreground on the music display is sized for that
    /// display (its own points), nowhere else; (c) a track change while PAUSED: the new cover is
    /// uploaded and drawn (the renderer's art and the overlay's both change, a frame is drawn).
    func deskMusicIssue9() {
        let full = musicSpec(full: .albumArt)
        func role(_ h: Host) -> String { String("\(h.view.perfMusicRole)".prefix(12)) }
        // (a) one display + keep playing, inside a span group whose own music display is another one.
        var g = SpanGroup(members: keys.prefix(3).map { SpanMember(key: $0) })
        g.musicDisplay = keys[1]
        for placed in [true, false] {
            let pl = placed ? MusicPlacement(target: .one(keys[0]), others: .keepPlaying) : nil
            _ = store.save(deskLibrary(3, music: full, placement: pl, own: [:], span: g))
            let hosts = makeViews(3, refresh: [60])
            for h in hosts { h.arm() }
            runLoop(until: CACurrentMediaTime() + 2.5)
            stop(hosts)
            let r = hosts.map { $0.view.perfRenderer }
            let fg = hosts.map { $0.view.perfOverlay?.isShowing == true }
            let spans = r.map { $0?.span != nil }
            if placed {
                expect(spans.allSatisfy { $0 }, "span + music on A: the style still spans all three (\(spans))")
                expect(fg == [true, false, false] && r[0]?.musicUnspanned == true && r[0]?.musicSpan == nil
                       && r[0]?.musicBackdrop == .albumArt(.album),
                       "span + music on A (others keep playing): A shows the foreground over its OWN backdrop (unspanned \(r[0]?.musicUnspanned == true)); foregrounds \(fg)")
                expect((1...2).allSatisfy { r[$0]?.musicBackdrop == MusicBackdrop.none && r[$0]?.musicSpan == nil && r[$0]?.musicUnspanned == false }
                       && hosts[1].view.perfMusicRole == .keepPlaying && hosts[2].view.perfMusicRole == .keepPlaying,
                       "…B and C: no music at all — no backdrop, no slice (\(role(hosts[1])), \(role(hosts[2])))")
                _ = still(hosts[0], "issue9-span-placed-A")
            } else {
                expect(fg == [false, true, false] && r.allSatisfy { $0?.musicUnspanned == false && $0?.musicBackdrop == .albumArt(.album) },
                       "music on every display + the span: today's span music — the foreground on the span's music display (B), the backdrop on all (\(fg))")
            }
            teardown(hosts)
        }
        // (b) mixed sizes: 16" built-in, 32" 6K (main), 27" at 1920 × 1080 — views at a quarter of their points.
        let mixed = [
            SpanDisplay(key: "MIX-BUILTIN", frame: CGRect(x: -1800, y: 0, width: 1800, height: 1169), pixels: CGSize(width: 3600, height: 2338),
                        scale: 2, physicalMM: CGSize(width: 346, height: 224), name: "Built-in"),
            SpanDisplay(key: "MIX-6K", frame: CGRect(x: 0, y: 0, width: 3008, height: 1692), pixels: CGSize(width: 6016, height: 3384),
                        scale: 2, physicalMM: CGSize(width: 697, height: 392), isMain: true, name: "6K"),
            SpanDisplay(key: "MIX-FHD", frame: CGRect(x: 3008, y: 300, width: 1920, height: 1080), pixels: CGSize(width: 3840, height: 2160),
                        scale: 2, physicalMM: CGSize(width: 597, height: 336), name: "27"),
        ]
        let mk = mixed.map(\.key)
        let sizes = mixed.map { CGSize(width: $0.frame.width / 4, height: $0.frame.height / 4) }
        for (label, placement, musicOn) in [("span", nil as MusicPlacement?, 1), ("placed on the built-in, backdrop", MusicPlacement(target: .one(mk[0]), others: .backdrop), 0)] {
            for layout in [MusicSpec.FullLayout.album, .cover] {
                var m = full; m.fullLayout = layout
                let mg = SpanGroup(members: mk.map { SpanMember(key: $0) })
                _ = store.save(deskLibrary(3, music: m, placement: placement, own: [:], span: mg, keys: mk))
                let hosts = makeViews(3, refresh: [60], desk: mixed, sizes: sizes)
                for h in hosts { h.arm() }
                runLoop(until: CACurrentMediaTime() + 2.5)
                stop(hosts)
                let fg = hosts.map { $0.view.perfOverlay?.isShowing == true }
                var want = [false, false, false]; want[musicOn] = true
                let ov = hosts[musicOn].view.perfOverlay
                let artRect = ov?.debugRects.first { $0.kind == "art" }?.rect
                let expected = MusicGeometry.artRect(layout.kind, size: sizes[musicOn])
                let sized = layout == .cover || artRect.map { abs($0.width - expected.width) < 1 && abs($0.minX - expected.minX) < 1 && abs($0.minY - expected.minY) < 1 } == true
                expect(fg == want && sized,
                       String(format: "mixed desk, %@, %@: the foreground only on %@ (%@), sized for its own %.0f × %.0f pt (art %@ vs %@)",
                              label, "\(layout)", mk[musicOn], "\(fg)", sizes[musicOn].width, sizes[musicOn].height,
                              artRect.map { "\($0.integral)" } ?? "-", "\(expected.integral)"))
                for (i, h) in hosts.enumerated() {
                    _ = still(h, "issue9-mixed-\(placement == nil ? "span" : "placed")-\(layout)-\(mk[i])",
                              w: Int(sizes[i].width * 2), h: Int(sizes[i].height * 2))
                }
                teardown(hosts)
            }
        }
        // (c) a track change while paused.
        let fakeDir = URL(fileURLWithPath: fixtures)
        let fake = fakeDir.appendingPathComponent("issue9-paused.json")
        func writeFake(_ title: String, _ id: String, _ art: String) {
            let now = Date().timeIntervalSince1970
            let d: [String: Any] = ["source": "spotify", "title": title, "artist": "Fixture", "album": title, "duration": 200.0,
                                    "position": 30.0, "positionAt": now - 5, "isPlaying": false, "pausedAt": now - 5,
                                    "artwork": art, "trackID": id, "updatedAt": now]
            try? JSONSerialization.data(withJSONObject: d).write(to: fake, options: .atomic)
        }
        let savedFake = ProcessInfo.processInfo.environment["DOTSTUDIO_MUSIC_FAKE"]
        setenv("DOTSTUDIO_MUSIC_FAKE", fake.path, 1)
        for layout in [MusicSpec.FullLayout.album, .cover] {
            var m = full; m.fullLayout = layout
            writeFake("Paused A", "spotify:track:issue9-a", "art-budapest.jpg")
            _ = store.save(deskLibrary(1, music: m, placement: nil, own: [:]))
            let hosts = makeViews(1, refresh: [60])
            for h in hosts { h.arm() }
            runLoop(until: CACurrentMediaTime() + 2.5)
            let v = hosts[0].view, r = v.perfRenderer
            let artA = r?.musicArtOnScreen, ovA = v.perfOverlay?.shownArt
            Thread.sleep(forTimeInterval: 0.02)
            writeFake("Paused B", "spotify:track:issue9-b", "art-fern.jpg")
            v.perfTicks.removeAll()
            runLoop(until: CACurrentMediaTime() + 2.5)
            stop(hosts)
            let artB = r?.musicArtOnScreen, fed = v.perfMusicFeed?.artwork
            let drawn = v.perfTicks.filter(\.drawn).count
            expect(artA != nil && artB != nil && artA !== artB && artB === fed,
                   "paused, \(layout): a new track's cover replaces the old one in the renderer (slot 7: \(artA != nil ? "A" : "-") → \(artB === fed ? "B" : artB === artA ? "still A" : "?"))")
            expect(ovA != nil && v.perfOverlay?.shownArt != ovA && v.perfOverlay?.shownArt == fed.map(ObjectIdentifier.init),
                   "paused, \(layout): the foreground shows the new cover too")
            expect(drawn >= 1, "paused, \(layout): frames drawn after the change (\(drawn))")
            _ = still(hosts[0], "issue9-paused-\(layout)-after")
            teardown(hosts)
        }
        if let savedFake { setenv("DOTSTUDIO_MUSIC_FAKE", savedFake, 1) }
    }
    let colour = "#3366cc"
    if mode == "desk" {
        print("desk: Settings › Displays on the screensaver — \(Int(pts.width))x\(Int(pts.height)) pt views at 2x, \(Int(seconds)) s, all on the main thread")
        let lib1 = deskLibrary(4, music: nil, placement: nil, own: [
            keys[1]: .color(colour), keys[2]: .off,
            keys[3]: .image(DisplayImage(file: "01-calahonda-cliff.jpg", builtIn: true, fill: .fit)),
        ])
        _ = store.save(lib1)
        expect(DisplayImage(file: "01-calahonda-cliff.jpg", builtIn: true).url(in: store).map { FileManager.default.fileExists(atPath: $0.path) } == true,
               "a built-in photo resolves to a file (CollectionSource.builtInPhotoURLs)")
        let hosts = makeViews(4, refresh: [120, 60, 60, 60])
        for h in hosts { h.arm() }
        var m = measure(hosts, label: "Bounce | colour | off | built-in photo (fit)")
        let a = m[0], b = m[1], c = m[2], d = m[3]
        expect(Double(a.drawn) >= a.asks * seconds * 0.8, String(format: "Bounce plays at the rate it asks (%.0f of %.0f fps; on battery the budget is 24)", Double(a.drawn) / seconds, a.asks))
        let totalB = hosts[1].view.perfRenderer?.hasDrawnFrame == true
        expect(totalB && b.drawn == 0 && b.asks <= 1.01, "colour: drawn, then 0 frames in \(Int(seconds)) s, the host asks \(String(format: "%.1f", b.asks)) fps")
        expect(c.drawn == 0 && hosts[2].view.perfRenderer?.hasDrawnFrame == false && c.asks <= 1.01 && hosts[2].view.perfMetalAlpha == 0,
               "off: nothing ever drawn (the renderer never drew a frame), the Metal view hidden, 1 tick a second")
        expect(hosts[3].view.perfRenderer?.hasDrawnFrame == true && d.drawn == 0 && d.asks <= 1.01, "picture: drawn, then 0 frames")
        expect(m.allSatisfy { $0.tickMax < 12 }, String(format: "no tick held the shared main thread (longest %.2f ms)", m.map(\.tickMax).max() ?? 0))
        // The picture changes (a file in media/, fill): it draws again, then holds again.
        let media = store.mediaDir.appendingPathComponent("desk-photo.jpg")
        try? FileManager.default.removeItem(at: media)
        try? FileManager.default.copyItem(at: CollectionSource.builtInPhotoURLs()[min(5, CollectionSource.builtInPhotoURLs().count - 1)], to: media)
        var lib2 = lib1
        var pins: [String: DisplayPin] = [:]
        DisplaySetups.editDisplay(&lib2, wallpaperPins: &pins, connected: (0..<4).map { DisplaySetups.Connected(keys[$0], "Desk \($0)", builtIn: $0 == 0) },
                                  key: keys[3]) { $0.screensaver = .image(DisplayImage(file: "desk-photo.jpg", fill: .fill)) }
        Thread.sleep(forTimeInterval: 0.01)
        _ = store.save(lib2)
        for h in hosts { h.view.perfTicks.removeAll() }
        runLoop(until: CACurrentMediaTime() + 2.5)
        let redrawn = hosts[3].view.perfTicks.filter(\.drawn).count
        expect(redrawn >= 1 && redrawn <= 2 && hosts[1].view.perfTicks.filter(\.drawn).isEmpty,
               "an edit to the picture: D redraws \(redrawn) frame(s), the colour stays held")
        m = measure(hosts, label: "after the edit", warm: 0.5)
        expect(m[3].drawn == 0 && hosts[3].view.perfHolding, "…and holds again")
        stop(hosts)
        if let img = still(hosts[1], "desk-B-colour") {
            let (r, g, bl) = pixel(img, img.width / 2, img.height / 2)
            expect(abs(r - 0x33) <= 1 && abs(g - 0x66) <= 1 && abs(bl - 0xcc) <= 1, "colour renders \(colour) exactly (got \(r),\(g),\(bl))")
        } else { expect(false, "colour: no offscreen frame") }
        if let img = still(hosts[3], "desk-D-picture-media-fill") {
            let p = rgba(img)
            let lum = Double(p.enumerated().filter { $0.offset % 4 != 3 }.map { Int($0.element) }.reduce(0, +)) / Double(p.count) * 4 / 3
            let (r0, g0, b0) = pixel(img, 2, 2)
            let (rs, gs, bs) = pixel(img, img.width / 2, 6)     // Wadi Rum's sky
            expect(lum > 10 && r0 + g0 + b0 > 0 && bs > rs + 30 && bs > gs,
                   String(format: "picture (fill) renders the photo to the corners, colours right (mean %.0f, sky %d,%d,%d)", lum, rs, gs, bs))
        } else { expect(false, "picture: no offscreen frame") }
        _ = still(hosts[0], "desk-A-bounce")
        teardown(hosts)
        // A built-in photo, fit: letterboxed black on a 16:10 view? (the photo's own aspect decides)
        let fitHosts = makeViews(4, refresh: [60])
        _ = store.save(lib1)
        for h in fitHosts { h.arm() }
        runLoop(until: CACurrentMediaTime() + 2.5)
        stop(fitHosts)
        if let img = still(fitHosts[3], "desk-D-builtin-fit") {
            let (r, g, b) = pixel(img, 2, img.height / 2), (rc, gc, bc) = pixel(img, img.width / 2, img.height / 2)
            expect(r + g + b == 0 && rc + gc + bc > 60, "a built-in photo, fit: letterboxed black at the sides, the photo in the middle")
        } else { expect(false, "built-in photo: no offscreen frame") }
        teardown(fitHosts)
    } else {
        print("deskmusic: music placed on A (Full Screen, Album Art), the others' parts — \(Int(seconds)) s each")
        /// Draws at the rate the view asks for (battery: 20/24, AC: the refresh), whatever that is.
        func plays(_ m: Measured) -> Bool { m.asks > 1.5 && Double(m.drawn) >= m.asks * seconds * 0.8 }
        /// The picture changes over time: a second offscreen frame 0.5 s later differs from `first`.
        func moves(_ first: CGImage?, _ h: Host, _ name: String) -> Bool {
            guard let a = first, let r = h.view.perfRenderer else { return false }
            r.timeBaseEpochOverride = epoch + 2
            defer { r.timeBaseEpochOverride = epoch }
            guard let b = r.renderFrame(width: a.width, height: a.height, settled: true) else { return false }
            let pa = rgba(a), pb = rgba(b)
            var sum = 0.0
            for i in pa.indices where i % 4 != 3 { sum += abs(Double(pa[i]) - Double(pb[i])) }
            let d = sum / Double(a.width * a.height * 3)
            print(String(format: "      %@: mean change over 2 s of picture time %.2f levels", name, d))
            return d > 0.05
        }
        let full = musicSpec(full: .albumArt)
        for others in [MusicPlacement.Others.backdrop, .artwork, .off, .keepPlaying] {
            let l = deskLibrary(3, music: full, placement: MusicPlacement(target: .one(keys[0]), others: others), own: [:])
            _ = store.save(l)
            let hosts = makeViews(3, refresh: [120, 60, 60])
            for h in hosts { h.arm() }
            let m = measure(hosts, label: "others: \(others.rawValue)")
            stop(hosts)
            expect(m.allSatisfy { $0.tickMax < 12 }, String(format: "no tick held the shared main thread (longest %.2f ms)", m.map(\.tickMax).max() ?? 0))
            let imgs = hosts.indices.map { still(hosts[$0], "deskmusic-\(others.rawValue)-\(keys[$0])") }
            switch others {
            case .backdrop:
                expect(plays(m[1]) && plays(m[2]) && moves(imgs[1], hosts[1], "B") && moves(imgs[2], hosts[2], "C"),
                       String(format: "backdrop: the others animate the living art (%.0f / %.0f fps, asking %.0f)",
                              Double(m[1].drawn) / seconds, Double(m[2].drawn) / seconds, m[1].asks))
                if let a = imgs[0], let b = imgs[1], let c = imgs[2] {
                    seam(a, b, "backdrop A|B (music display | backdrop)")
                    seam(b, c, "backdrop B|C")
                }
            case .artwork:
                expect(plays(m[1]) && moves(imgs[1], hosts[1], "B"),
                       String(format: "artwork: the others draw the album art (it drifts; %.0f fps, asking %.0f)", Double(m[1].drawn) / seconds, m[1].asks))
                if let b = imgs[1], let c = imgs[2] { seam(b, c, "artwork B|C") }
            case .off:
                expect(m[1].drawn == 0 && m[2].drawn == 0 && m[1].asks <= 1.01 && hosts[1].view.perfHolding,
                       "off: black while music plays, 0 fps once there (asks \(String(format: "%.1f", m[1].asks)))")
                if let b = imgs[1] {
                    let (r, g, bl) = pixel(b, b.width / 2, b.height / 2)
                    expect(r + g + bl == 0, "off: the frame is black (\(r),\(g),\(bl))")
                }
            case .keepPlaying:
                let r = hosts[1].view.perfRenderer
                expect(plays(m[1]) && r?.musicBackdrop == MusicBackdrop.none && r?.musicSpan == nil
                       && hosts[1].view.perfRenderer?.preset?.name == "Bounce",
                       String(format: "keepPlaying: Bounce plays on, no music (%.0f fps, asking %.0f)", Double(m[1].drawn) / seconds, m[1].asks))
            }
            teardown(hosts)
        }
        deskMusicIssue9()
    }
    SaverScreens.perfOverride = nil
    print("  PNGs: \(outDir.path)")
    print(fails == 0 ? "\(mode): PASS" : "\(mode): \(fails) FAILED")
    exit(fails == 0 ? 0 : 1)
case "idle":
    print("idle: per SECOND with nothing (or 1 Hz ticks) drawn  [call = render thread CPU]")
    let base = Snap()
    runLoop(until: CACurrentMediaTime() + seconds)
    let baseEnd = Snap()
    print(String(format: "baseline (no wallpaper)          wk %6.1f/s  proc %6.3f ms/s",
                 Double(baseEnd.wk - base.wk) / (baseEnd.t - base.t), (baseEnd.proc - base.proc) / (baseEnd.t - base.t) * 1000))
    for s in scenarios where s.music == nil && (s.name == "Liquid Chrome" || s.name == "Flip Clock") {
        let rig = WallpaperRig(s)
        rig.state(s, fps: 30)
        runLoop(until: CACurrentMediaTime() + 1.0)
        rig.state(s, fps: 30, canDraw: false)
        runLoop(until: CACurrentMediaTime() + 0.5)
        report(measureLoop(rig, name: s.name + " paused", fps: 30))
        rig.state(s, fps: 30, visible: false)
        runLoop(until: CACurrentMediaTime() + 0.5)
        report(measureLoop(rig, name: s.name + " covered", fps: 30))
        if s.name == "Flip Clock" {
            rig.state(s, fps: 30)
            runLoop(until: CACurrentMediaTime() + 0.5)
            report(measureLoop(rig, name: s.name + " ticking", fps: 30, extra: "(1 Hz ticks + minute burst)"))
        }
        rig.loop.removeAll()
        runLoop(until: CACurrentMediaTime() + 0.3)
    }
default:
    print("unknown mode \(mode)"); exit(2)
}
exit(0)
