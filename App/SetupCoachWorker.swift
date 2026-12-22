//  SetupCoachWorker.swift — how the setup coach (SetupCoach.swift) reads System Settings: every
//  Accessibility call, on a thread of its own. Read-only; what a capture means is decided in
//  SetupCoachMatch.swift.

import AppKit
import ApplicationServices

// MARK: - The worker (all Accessibility calls)

/// Runs on its own thread with its own run loop, so a stalled AX call never blocks the UI.
/// Captures System Settings' tree (BFS, node + time budget), re-reads the current targets'
/// frames at 10 Hz, rescans on AX notifications and once a second, and checks which other
/// windows sit in front of Settings.
final class CoachWorker: @unchecked Sendable {
    var onObservation: ((CoachObservation) -> Void)?

    private let strings: CoachStrings
    private let ourPID: pid_t
    private let keepTree: Bool
    private var thread: Thread?
    private var runLoop: CFRunLoop?
    private let ready = DispatchSemaphore(value: 0)
    private var stopped = false
    private var timer: CFRunLoopTimer?

    // Worker-thread state
    private var settingsPID: pid_t?
    private var extensionPIDs: [pid_t] = []
    private var skipUntil: [pid_t: Date] = [:]
    private var lastExtensionScan = Date.distantPast
    private var observers: [pid_t: AXObserver] = [:]
    private var dirty = true
    private var valueDirty = false
    private var lastTick = Date.distantPast
    private var cadence = Cadence(fast: 0.1, full: 1, dirty: 0.25, value: 1)
    private var lastFull = Date.distantPast
    private var tree = AXNodeSnapshot("AXApplication")
    private var refs: [Int: AXUIElement] = [:]
    private var paths: [Int: [Int]] = [:]
    private var scene = CoachScene()
    private var lastPublished: (scene: CoachScene, occluders: [CGRect], onScreen: Bool)?

    static let maxNodes = 4000
    static let maxScanTime: CFTimeInterval = 0.35
    static let notifications = [
        kAXWindowCreatedNotification, kAXWindowMovedNotification, kAXWindowResizedNotification,
        kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification, kAXFocusedUIElementChangedNotification,
        kAXValueChangedNotification, kAXUIElementDestroyedNotification, kAXCreatedNotification,
        kAXSelectedChildrenChangedNotification, kAXLayoutChangedNotification, kAXSheetCreatedNotification,
        kAXTitleChangedNotification,
    ]

    init(strings: CoachStrings, ourPID: pid_t, keepTree: Bool) {
        self.strings = strings
        self.ourPID = ourPID
        self.keepTree = keepTree
    }

    func start() {
        let t = Thread { [self] in self.threadMain() }
        t.name = "DotStudio.SetupCoach.AX"
        t.qualityOfService = .userInitiated
        thread = t
        t.start()
        ready.wait()
    }

    func stop() {
        perform { [self] in
            self.stopped = true
            self.teardown()
            if let rl = self.runLoop { CFRunLoopStop(rl) }
        }
    }

    func setSettingsPID(_ pid: pid_t?) {
        perform { [self] in
            guard self.settingsPID != pid else { return }
            self.settingsPID = pid
            self.lastExtensionScan = .distantPast
            self.resetObservers()
            self.dirty = true
        }
    }

    private func perform(_ block: @escaping () -> Void) {
        guard let rl = runLoop else { return }
        CFRunLoopPerformBlock(rl, CFRunLoopMode.defaultMode.rawValue, block)
        CFRunLoopWakeUp(rl)
    }

    private func threadMain() {
        runLoop = CFRunLoopGetCurrent()
        // AX calls give up after 0.25 s instead of the default 6 s.
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.25)
        let t = CFRunLoopTimerCreateWithHandler(kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + 0.05, 0.1, 0, 0) { [self] _ in
            self.tickOnWorker()
        }
        timer = t
        CFRunLoopAddTimer(runLoop, t, .defaultMode)
        ready.signal()
        while !stopped {
            autoreleasepool { _ = CFRunLoopRunInMode(.defaultMode, 1, false) }
        }
        teardown()
        runLoop = nil
    }

    private func teardown() {
        if let t = timer { CFRunLoopTimerInvalidate(t); timer = nil }
        resetObservers()
        refs.removeAll()
        onObservation = nil
    }

    // MARK: Observers

    private func resetObservers() {
        for (pid, obs) in observers {
            let app = AXUIElementCreateApplication(pid)
            for n in Self.notifications { AXObserverRemoveNotification(obs, app, n as CFString) }
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
        }
        observers.removeAll()
    }

    private func ensureObservers(_ pids: [pid_t]) {
        for pid in observers.keys where !pids.contains(pid) {
            if let obs = observers.removeValue(forKey: pid) {
                CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
            }
        }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for pid in pids where observers[pid] == nil {
            var obs: AXObserver?
            let callback: AXObserverCallback = { _, _, notification, refcon in
                guard let refcon else { return }
                let worker = Unmanaged<CoachWorker>.fromOpaque(refcon).takeUnretainedValue()
                worker.noted(notification as String)
            }
            guard AXObserverCreate(pid, callback, &obs) == .success, let obs else { continue }
            let app = AXUIElementCreateApplication(pid)
            for n in Self.notifications { AXObserverAddNotification(obs, app, n as CFString, refcon) }
            CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(obs), .defaultMode)
            observers[pid] = obs
        }
    }

    /// An AX notification (worker thread): moves and resizes only need the targets'
    /// frames re-read (next tick); anything else asks for a new capture.
    private func noted(_ notification: String) {
        if notification == kAXWindowMovedNotification || notification == kAXWindowResizedNotification { return }
        // Value changes stream in (sliders, previews, scroll bars): at most one capture a second.
        if notification == kAXValueChangedNotification { valueDirty = true; return }
        dirty = true
    }

    /// How often to look (main actor → worker): lighter when neither System Settings nor the
    /// guide is in front, and in Low Power Mode.
    func setCadence(active: Bool, lowPower: Bool) {
        perform { [self] in
            switch (active, lowPower) {
            case (true, false): self.cadence = Cadence(fast: 0.1, full: 1, dirty: 0.25, value: 1)
            case (true, true): self.cadence = Cadence(fast: 0.25, full: 2, dirty: 0.5, value: 1.5)
            case (false, _): self.cadence = Cadence(fast: 0.5, full: 2, dirty: 1, value: 2)
            }
        }
    }

    struct Cadence {
        /// Re-read the targets' frames this often.
        var fast: TimeInterval
        /// A full capture at least this often.
        var full: TimeInterval
        /// …and after a structural AX notification, no sooner than this.
        var dirty: TimeInterval
        /// …and after value changes, no sooner than this.
        var value: TimeInterval
    }

    // MARK: Tick

    private func tickOnWorker() {
        guard !stopped else { return }
        let now = Date()
        // The timer runs at 10 Hz; slower cadences skip ticks.
        guard now.timeIntervalSince(lastTick) >= cadence.fast - 0.02 else { return }
        lastTick = now
        guard let pid = settingsPID else {
            if now.timeIntervalSince(lastFull) >= 1 {
                lastFull = now
                publish(CoachObservation(), force: true)
            }
            return
        }
        if now.timeIntervalSince(lastExtensionScan) >= 2 {
            lastExtensionScan = now
            extensionPIDs = Self.wallpaperExtensionPIDs()
            ensureObservers([pid] + extensionPIDs)
        }
        let since = now.timeIntervalSince(lastFull)
        if (dirty && since >= cadence.dirty) || (valueDirty && since >= cadence.value) || since >= cadence.full {
            fullCapture(pid: pid)
        } else {
            fastUpdate(pid: pid)
        }
    }

    private func fullCapture(pid: pid_t) {
        dirty = false
        valueDirty = false
        let now = Date()
        lastFull = now
        skipUntil = skipUntil.filter { $0.value > now }
        let apps = [pid] + extensionPIDs.filter { skipUntil[$0] == nil }
        let result = AXCapture.capture(pids: apps, maxNodes: Self.maxNodes, maxTime: Self.maxScanTime)
        for p in result.unresponsive { skipUntil[p] = now.addingTimeInterval(10) }
        tree = result.tree
        refs = result.refs
        paths = result.paths
        scene = CoachMatcher.match(tree, strings: strings)
        var obs = observe(pids: Set(apps))
        obs.tree = keepTree ? tree : nil
        obs.axError = result.error
        obs.axDenied = result.denied
        publish(obs, force: true)
    }

    /// Re-read only the elements behind the current targets (a few AX calls), re-match.
    private func fastUpdate(pid: pid_t) {
        guard !scene.ids.isEmpty else {
            let obs = observe(pids: Set([pid] + extensionPIDs))
            publish(obs, force: false)
            return
        }
        var changed = false
        for id in scene.ids {
            guard let el = refs[id], let path = paths[id] else { continue }
            switch AXCapture.frameAndSelection(el) {
            case .gone:
                dirty = true
            case .ok(let frame, let selected):
                changed = AXCapture.patch(&tree, path: path[...], frame: frame, selected: selected) || changed
            case .failed:
                break
            }
        }
        if changed { scene = CoachMatcher.match(tree, strings: strings) }
        publish(observe(pids: Set([pid] + extensionPIDs)), force: false)
    }

    /// Whether a Settings window is on screen, and which other windows are in front of it.
    private func observe(pids: Set<pid_t>) -> CoachObservation {
        var obs = CoachObservation()
        obs.scene = scene
        obs.settingsRunning = true
        guard let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return obs }
        var occluders: [CGRect] = []
        for w in list {   // front to back
            guard let owner = (w[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  let layer = (w[kCGWindowLayer as String] as? NSNumber)?.intValue,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: b) else { continue }
            if pids.contains(owner) && layer == 0 {
                obs.settingsOnScreen = true
                break
            }
            let alpha = (w[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1
            if layer == 0 && owner != ourPID && alpha > 0.05 && bounds.width > 40 && bounds.height > 40 {
                occluders.append(bounds)
            }
        }
        obs.occluders = occluders
        return obs
    }

    private func publish(_ obs: CoachObservation, force: Bool) {
        let key = (obs.scene, obs.occluders, obs.settingsOnScreen)
        if !force, let last = lastPublished, last.scene == key.0, last.occluders == key.1, last.onScreen == key.2 { return }
        lastPublished = key
        onObservation?(obs)
    }

    /// The Wallpaper settings extension's processes (System Settings shows the Wallpaper page
    /// from there; on some versions its sheet is that process's own window).
    static func wallpaperExtensionPIDs() -> [pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let got = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard got > 0 else { return [] }
        var buf = [CChar](repeating: 0, count: 4096)
        let uid = getuid()
        var out: [pid_t] = []
        for pid in pids.prefix(Int(got)) where pid > 0 {
            guard proc_pidpath(pid, &buf, UInt32(buf.count)) > 0 else { continue }
            let path = String(cString: buf)
            guard path.hasPrefix("/System/Library/ExtensionKit/Extensions/"),
                  path.contains("/Wallpaper.appex/") || path.contains("/ScreenSaver") else { continue }
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            if proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size, info.pbsi_uid != uid { continue }
            out.append(pid)
        }
        return out
    }
}

// MARK: - Capturing the AX tree

enum AXCapture {
    static let attributes: [String] = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXIdentifierAttribute, kAXTitleAttribute,
        kAXDescriptionAttribute, kAXValueAttribute, kAXHelpAttribute, kAXPositionAttribute,
        kAXSizeAttribute, kAXSelectedAttribute, kAXMainAttribute, kAXChildrenAttribute,
    ]

    static let deniedMessage = "Accessibility is turned off for DotStudio"

    struct Result {
        var tree: AXNodeSnapshot
        var refs: [Int: AXUIElement]
        var paths: [Int: [Int]]
        var error: String?
        /// Processes that didn't answer (skipped for a while: each costs a timeout).
        var unresponsive: [pid_t] = []
        /// macOS refused Accessibility (kAXErrorAPIDisabled).
        var denied = false
    }

    private final class Box {
        var node: AXNodeSnapshot
        var kids: [Box] = []
        init(_ n: AXNodeSnapshot) { node = n }
    }

    /// Breadth first from each app's windows, up to `maxNodes` elements or `maxTime` seconds.
    static func capture(pids: [pid_t], maxNodes: Int, maxTime: CFTimeInterval) -> Result {
        let start = CACurrentMediaTime()
        let root = Box(AXNodeSnapshot("AXApplication", title: "System Settings"))
        var refs: [Int: AXUIElement] = [:]
        var queue: [(AXUIElement, Box, Int)] = []
        var nextID = 0
        var error: String?
        var unresponsive: [pid_t] = []
        for pid in pids {
            let app = AXUIElementCreateApplication(pid)
            var windowsRef: CFTypeRef?
            let err = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsRef)
            if err == .apiDisabled { error = deniedMessage }
            else if err == .cannotComplete {
                if pid == pids.first { error = "System Settings isn't answering" } else { unresponsive.append(pid) }
            }
            guard err == .success, let windows = windowsRef as? [AnyObject] else { continue }
            var focusedRef: CFTypeRef?
            AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &focusedRef)
            for w in windows where CFGetTypeID(w) == AXUIElementGetTypeID() {
                let el = unsafeBitCast(w, to: AXUIElement.self)
                var n = AXNodeSnapshot("AXWindow")
                if let f = focusedRef, CFEqual(f, el) { n.focused = true }
                let box = Box(n)
                root.kids.append(box)
                queue.append((el, box, 0))
            }
        }
        var head = 0
        while head < queue.count {
            if nextID >= maxNodes || CACurrentMediaTime() - start > maxTime { break }
            let (el, box, depth) = queue[head]; head += 1
            let id = nextID; nextID += 1
            refs[id] = el
            box.node.id = id
            guard let values = read(el, attributes) else { continue }
            let wasFocused = box.node.focused
            fill(&box.node, values)
            if wasFocused == true { box.node.focused = true }
            if box.node.role == "AXMenuBar" || depth >= 60 { continue }
            if let kids = values[kAXChildrenAttribute] as? [AnyObject] {
                for k in kids.prefix(400) where CFGetTypeID(k) == AXUIElementGetTypeID() {
                    let child = Box(AXNodeSnapshot("AXUnknown"))
                    box.kids.append(child)
                    queue.append((unsafeBitCast(k, to: AXUIElement.self), child, depth + 1))
                }
            }
        }
        // Unvisited boxes (budget ran out) are dropped.
        var paths: [Int: [Int]] = [:]
        func build(_ b: Box, path: [Int]) -> AXNodeSnapshot {
            var n = b.node
            if let id = n.id { paths[id] = path }
            var kids: [AXNodeSnapshot] = []
            for k in b.kids where k.node.id != nil {
                kids.append(build(k, path: path + [kids.count]))
            }
            n.children = kids
            return n
        }
        var tree = root.node
        var kids: [AXNodeSnapshot] = []
        for k in root.kids where k.node.id != nil { kids.append(build(k, path: [kids.count])) }
        tree.children = kids
        return Result(tree: tree, refs: refs, paths: paths, error: error, unresponsive: unresponsive,
                      denied: error != nil && error == deniedMessage)
    }

    /// Several attributes in one round trip; missing ones are left out.
    static func read(_ el: AXUIElement, _ names: [String]) -> [String: AnyObject]? {
        var values: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(el, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
        guard err == .success, let arr = values as? [AnyObject], arr.count == names.count else { return nil }
        var out: [String: AnyObject] = [:]
        for (name, v) in zip(names, arr) {
            if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(unsafeBitCast(v, to: AXValue.self)) == .axError { continue }
            out[name] = v
        }
        return out
    }

    private static func string(_ o: AnyObject?) -> String? {
        if let s = o as? String { return s.count > 200 ? String(s.prefix(200)) : s }
        if let n = o as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.stringValue }
        if let n = o as? NSNumber { return n.boolValue ? "1" : "0" }
        return nil
    }

    static func frame(_ values: [String: AnyObject]) -> CGRect? {
        guard let p = values[kAXPositionAttribute], let s = values[kAXSizeAttribute],
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(p, to: AXValue.self), .cgPoint, &pt),
              AXValueGetValue(unsafeBitCast(s, to: AXValue.self), .cgSize, &sz) else { return nil }
        return CGRect(origin: pt, size: sz)
    }

    private static func fill(_ n: inout AXNodeSnapshot, _ v: [String: AnyObject]) {
        n.role = (v[kAXRoleAttribute] as? String) ?? "AXUnknown"
        n.subrole = v[kAXSubroleAttribute] as? String
        n.identifier = v[kAXIdentifierAttribute] as? String
        n.title = string(v[kAXTitleAttribute])
        n.label = string(v[kAXDescriptionAttribute])
        n.value = string(v[kAXValueAttribute])
        n.help = string(v[kAXHelpAttribute])
        n.frame = frame(v)
        if let s = v[kAXSelectedAttribute] as? NSNumber { n.selected = s.boolValue }
        if let m = v[kAXMainAttribute] as? NSNumber, m.boolValue { n.focused = true }
    }

    enum Reread {
        case ok(CGRect?, Bool?)
        /// The element is gone (destroyed or replaced): capture again.
        case gone
        case failed
    }

    static func frameAndSelection(_ el: AXUIElement) -> Reread {
        let names = [kAXPositionAttribute, kAXSizeAttribute, kAXSelectedAttribute]
        var values: CFArray?
        let err = AXUIElementCopyMultipleAttributeValues(el, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values)
        if err == .invalidUIElement { return .gone }
        guard err == .success, let arr = values as? [AnyObject], arr.count == names.count else { return .failed }
        var out: [String: AnyObject] = [:]
        for (name, v) in zip(names, arr) {
            if CFGetTypeID(v) == AXValueGetTypeID(), AXValueGetType(unsafeBitCast(v, to: AXValue.self)) == .axError {
                if name == kAXPositionAttribute { return .gone }
                continue
            }
            out[name] = v
        }
        return .ok(frame(out), (out[kAXSelectedAttribute] as? NSNumber)?.boolValue)
    }

    /// Writes a re-read frame/selection into the captured tree; true when it changed.
    static func patch(_ t: inout AXNodeSnapshot, path: ArraySlice<Int>, frame: CGRect?, selected: Bool?) -> Bool {
        guard let i = path.first else {
            var changed = false
            if t.frame != frame { t.frame = frame; changed = true }
            if let selected, t.selected != selected { t.selected = selected; changed = true }
            return changed
        }
        guard t.children.indices.contains(i) else { return false }
        return patch(&t.children[i], path: path.dropFirst(), frame: frame, selected: selected)
    }
}
