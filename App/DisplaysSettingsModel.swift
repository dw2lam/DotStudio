//  DisplaysSettingsModel.swift — the app's side of display setups (issue #7): keeps the library's
//  setups (Shared/DisplaySetup.swift) in step with the connected displays, the old per-display
//  pins in step with the setup, and drives Settings › Displays, the new-display card, the
//  "Switched to <setup>" note and "Identify Displays".
//
//    • Connected displays change (DisplayRoster), the app launches, or the library / wallpaper
//      pins change → DisplaySetups.sync: the saved setup for this set comes back (or a new one is
//      made from the one it grew out of), and pins set elsewhere (a card's Displays menu, an
//      assistant) are taken into the setup.
//    • Settings › Displays edits the setup itself (`edit`: its spans, music) or a display's own
//      settings (`setOverride`: stored per display, connected or remembered — they always apply),
//      then mirrors the pins. `selected` is the display the map has picked (`multi`: several,
//      ⇧/⌘-clicked, to span); both reset when the pane goes away.
//    • The alignment lines on the real displays (SpanAlignmentWindows) show only WHILE a span is
//      being arranged — a drag on the map, a Size or Bezel edit — and fade out `linger` seconds
//      after the last saved one (a drag held still keeps them). They're torn down whenever the
//      map goes away (onDisappear — lines only: the grouped Form also fires it on scrolling the
//      map out of view) or the Displays pane does (Settings closed or another pane: the selection
//      resets too), a window closes or resigns key, or the app goes to the
//      background (issue #9: they used to stay up for as long as the map showed a span, and
//      came back on reopening).
//    • A display never seen before (Ask): a quiet card — "<Name> connected. DotStudio isn't its
//      screensaver yet." — only when the wallpaper store says DotStudio isn't its screensaver.
//    • Which connected displays have DotStudio as their screensaver (macOS keeps it per display and
//      Space; WallpaperStoreReader): the Screensaver card says "Not set on <display>" with a fix.
//
//  Main thread. Shots and demos drive it through `setDemo…`.

import AppKit
import Combine
import SwiftUI

final class DisplaySetupCenter: ObservableObject {
    static let shared = DisplaySetupCenter()

    /// Connected displays whose screensaver isn't DotStudio (keys), when the store could be read.
    @Published private(set) var notChosen: Set<String> = []
    /// "Switched to Home desk": the setup restored by the last change of displays (cleared when
    /// seen or after a while).
    @Published private(set) var switchNote: String?
    /// The new display the card is about (the first one waiting), if any.
    @Published private(set) var newDisplay: DisplayInfo?

    private weak var model: AppModel?
    private var subs: Set<AnyCancellable> = []
    /// The set of displays used last (sorted keys); nil until the first sync.
    private var lastKeys: [String]?
    private var syncing = false
    private var noteTimer: Timer?
    private var chosenTask: Task<Void, Never>?
    /// Shots: the per-display screensaver choice to pretend (key → DotStudio is its screensaver).
    private var demoChosen: [String: Bool]?

    // MARK: Lifecycle

    /// After WallpaperController.attach (the wallpaper's pins are read from it).
    func attach(model: AppModel) {
        guard self.model == nil else { return }
        self.model = model
        DisplayRoster.shared.$displays
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.sync(reason: "displays")
                self?.refreshChosen()
            }
            .store(in: &subs)
        model.$library
            .receive(on: DispatchQueue.main)        // $library fires in willSet
            .sink { [weak self] _ in self?.sync(reason: "library") }
            .store(in: &subs)
        WallpaperController.shared.$settings
            .receive(on: DispatchQueue.main)
            .map(\.displayStyles)
            .removeDuplicates()
            .sink { [weak self] _ in self?.sync(reason: "wallpaper pins") }
            .store(in: &subs)
        model.$setupStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshChosen() }
            .store(in: &subs)
        // Leaving Settings › Displays (Done, Esc, another pane): nothing of it stays up, and it
        // opens fresh next time. ($settingsPane fires in willSet, with the new value.)
        model.$settingsPane
            .removeDuplicates()
            .sink { [weak self] pane in if pane != .displays { self?.paneDisappeared() } }
            .store(in: &subs)
        // The lines never outlive the moment: the app in the background, a window closing or
        // losing key (the main window put away hides the Settings sheet without a disappear).
        let nc = NotificationCenter.default
        for name in [NSApplication.didResignActiveNotification, NSApplication.didHideNotification] {
            nc.publisher(for: name).sink { [weak self] _ in self?.closeArrangement() }.store(in: &subs)
        }
        for name in [NSWindow.willCloseNotification, NSWindow.didResignKeyNotification] {
            nc.publisher(for: name)
                .sink { [weak self] n in
                    guard let self, let w = n.object as? NSWindow, !SpanAlignmentWindows.owns(w) else { return }
                    self.closeArrangement()
                }
                .store(in: &subs)
        }
    }

    private var connected: [DisplaySetups.Connected] {
        DisplayRoster.shared.displays.map { DisplaySetups.Connected($0.key, $0.name, builtIn: $0.isBuiltIn) }
    }

    /// The library, for Settings' sidebar (whether the Displays pane shows).
    var libraryForPane: Library? { model?.library }

    /// The setup for the connected displays now (nil before the first sync, or without displays).
    var current: DisplaySetup? {
        guard let model else { return nil }
        return model.library.displaySetup(for: DisplayRoster.shared.displays.map(\.key))
    }

    /// All saved setups, the current one first, then the most recently used.
    var setups: [DisplaySetup] {
        let all = model?.library.displaySetups ?? []
        let cur = current?.id
        return all.sorted { a, b in
            if (a.id == cur) != (b.id == cur) { return a.id == cur }
            return (a.seen ?? 0) > (b.seen ?? 0)
        }
    }

    // MARK: Sync

    /// Setups ↔ connected displays ↔ pins (DisplaySetups.sync), written back only on a change.
    func sync(reason: String, precedence: DisplaySetups.Precedence = .auto) {
        guard let model, !syncing else { return }
        let conn = connected
        guard !conn.isEmpty else { return }
        syncing = true
        defer { syncing = false }
        var lib = model.library
        let w = WallpaperController.shared
        var wall = w.settings.displayStyles
        let r = DisplaySetups.sync(&lib, wallpaperPins: &wall, connected: conn, previous: lastKeys,
                                   precedence: precedence)
        let hadLast = lastKeys != nil
        lastKeys = conn.map(\.key).sorted()
        if r.changed {
            if lib.displaySetups != model.library.displaySetups || lib.displayStyles != model.library.displayStyles
                || lib.displayPrefs != model.library.displayPrefs || lib.knownDisplays != model.library.knownDisplays {
                model.library.displaySetups = lib.displaySetups
                model.library.displayStyles = lib.displayStyles
                model.library.displayPrefs = lib.displayPrefs
                model.library.knownDisplays = lib.knownDisplays
                model.save()
            }
            if wall != w.settings.displayStyles { w.update { $0.displayStyles = wall } }
        }
        if r.created || r.switched || r.migrated {
            Breadcrumbs.note("displays (\(reason)): setup \(r.created ? "new" : "restored")\(r.migrated ? " (migrated pins)" : "")"
                             + " — \(conn.count) display(s)\(r.newDisplays.isEmpty ? "" : ", \(r.newDisplays.count) new")")
        }
        // A saved setup came back because the displays changed while running: say so, once.
        if r.switched, !r.created, hadLast, let s = current { showSwitchNote("Switched to \(s.title)") }
        // ("Use Same as Others" / "Do Nothing": a new display simply follows; nothing is asked.)
        updateNewDisplay()
    }

    /// Edit the current setup (Settings › Displays): the setup wins over the pins, which follow it.
    func edit(_ change: (inout DisplaySetup) -> Void) {
        guard let model else { return }
        let conn = connected
        guard !conn.isEmpty else { return }
        syncing = true
        var lib = model.library
        let w = WallpaperController.shared
        var wall = w.settings.displayStyles
        DisplaySetups.edit(&lib, wallpaperPins: &wall, connected: conn, change)
        lastKeys = conn.map(\.key).sorted()
        if lib != model.library {
            model.library = lib
            model.save()
        }
        if wall != w.settings.displayStyles { w.update { $0.displayStyles = wall } }
        syncing = false
        updateNewDisplay()
    }

    // MARK: Actions (Settings › Displays)

    /// Shots and demos: how the desk plays, as dotstudio-mcp's displays.mode sets it (Settings ›
    /// Displays no longer asks).
    func setDemo(play: DisplaySetup.Play) {
        guard let model else { return }
        let conn = connected
        guard !conn.isEmpty else { return }
        var lib = model.library
        var wall = WallpaperController.shared.settings.displayStyles
        DisplaySetups.editAll(&lib, wallpaperPins: &wall, connected: conn) { l, s in
            DisplaySetups.setPlay(&l, &s, play, order: conn.map(\.key))
        }
        if lib != model.library { model.library = lib }
        if wall != WallpaperController.shared.settings.displayStyles { WallpaperController.shared.update { $0.displayStyles = wall } }
    }

    /// One of a display's own settings (nil = "Same as others"). It belongs to the display —
    /// connected or remembered — and plays at once (its desk's `mode` becomes custom, what older
    /// builds read: takeOwn).
    func setOverride(_ key: String, _ change: (inout DisplayOverrides) -> Void) {
        guard let model else { return }
        let conn = connected
        syncing = true
        var lib = model.library
        let w = WallpaperController.shared
        var wall = w.settings.displayStyles
        DisplaySetups.editDisplay(&lib, wallpaperPins: &wall, connected: conn, key: key, takeEffect: true, change)
        if !conn.isEmpty { lastKeys = conn.map(\.key).sorted() }
        if lib != model.library {
            model.library = lib
            model.save()
        }
        if wall != w.settings.displayStyles { w.update { $0.displayStyles = wall } }
        syncing = false
    }

    /// Every setting on a display back to the default.
    func reset(_ key: String) { setOverride(key) { $0 = DisplayOverrides() } }

    /// What one surface shows on a display (its own settings): nil = the default.
    func setContent(_ key: String, _ content: DisplayContent?, for surface: DisplaySurface) {
        Breadcrumbs.note("displays: \(surface.rawValue) → \(Self.kind(content))")
        setOverride(key) { $0.setContent(content, for: surface) }
    }

    private static func kind(_ c: DisplayContent?) -> String {
        switch c {
        case nil, .style(nil)?: return "default"
        case .style?: return "style"
        case .color?: return "colour"
        case .image?: return "image"
        case .off?: return "off"
        }
    }

    /// A picture the user picked for a display: copied into the store's media folder (where the
    /// sandboxed saver reads it, as the Source's own image is), then shown on `surface`, keeping
    /// the fill it had. False when the copy failed (the alert says why).
    @discardableResult
    func importImage(_ url: URL, for key: String, surface: DisplaySurface) -> Bool {
        guard let model else { return false }
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        do {
            let name = try model.store.importMedia(from: url)
            var fill = SpanGroup.Fill.fill
            if case .image(let i) = model.library.ownSettings(key).content(surface) { fill = i.fill }
            setContent(key, .image(DisplayImage(file: name, fill: fill)), for: surface)
            return true
        } catch {
            NSLog("DotStudio display image import failed: \(error)")
            model.storeAlert = StoreAlert(title: "Couldn't Import Image",
                                          message: "“\(url.lastPathComponent)” couldn't be copied into your library: \(error.localizedDescription)")
            return false
        }
    }

    /// Where music shows on this desk (nil or every display = as before). Goes through the
    /// setup like the other desk-wide choices. Music put on a display that's in a span makes it
    /// that span's music member too (SpanGroup.musicDisplay), so the span's presentation and the
    /// desk's placement never name two different displays.
    func setMusic(_ placement: MusicPlacement?) {
        Breadcrumbs.note("displays: music \(placement.map { $0.isDefault ? "all" : "one, others \($0.others.rawValue)" } ?? "all")")
        edit { s in
            s.music = (placement?.isDefault ?? true) ? nil : placement
            if case .one(let k?)? = placement?.target, let i = s.spans.firstIndex(where: { $0.members.contains { $0.key == k } }) {
                s.spans[i].musicDisplay = k
            }
        }
    }

    /// A display's own settings in effect on this desk (empty: it plays the default or a span
    /// covers everything it shows) — what the map marks.
    func effectiveOwn(_ key: String, in setup: DisplaySetup) -> DisplayOverrides {
        model?.library.effectiveOverrides(key, in: setup) ?? DisplayOverrides()
    }

    /// What a surface shows on a connected display now (a span's style, its own content, or the default).
    func content(_ key: String, in setup: DisplaySetup, surface: DisplaySurface) -> DisplayContent {
        model?.library.content(key, in: setup, surface: surface) ?? .style(nil)
    }

    /// Forget a remembered display (never a connected one: it would only be remembered again).
    func forget(_ key: String) {
        guard let model, DisplayRoster.shared.display(key) == nil else { return }
        Breadcrumbs.note("displays: forget a display")
        model.library.forgetDisplay(key)
        model.save()
        if selected == key { selected = nil }
    }

    /// Take a display out of its span group (a group left with one display ends).
    func leaveSpan(_ key: String) {
        Breadcrumbs.note("displays: leave a span")
        if let g = current?.span(containing: key), arranging == g.id { closeArrangement() }
        edit { $0.removeFromSpan(key) }
    }

    /// A display joins a span group (leaving any other).
    func joinSpan(_ key: String, _ id: UUID) {
        Breadcrumbs.note("displays: join a span")
        edit { $0.setState(key, .spanned(id)) }
    }

    // MARK: Selection (the display map)

    /// The display whose settings show under the map (a connected one, or a remembered one);
    /// nil = the first connected display.
    @Published var selected: String?
    /// Displays ⇧/⌘-clicked on the map, in click order (two or more: "Span These Displays");
    /// empty = one display is selected.
    @Published private(set) var multi: [String] = []
    /// The selected display's "More" rows are open.
    @Published var moreOpen = false

    func select(_ key: String?) {
        if !multi.isEmpty { multi = [] }
        guard selected != key else { return }
        selected = key
    }

    /// ⇧/⌘-click: add a connected display to the selection, or take it out (from one selected
    /// display, it and the clicked one). Back to one: that one is selected.
    func toggleMulti(_ key: String) {
        let roster = DisplayRoster.shared
        guard roster.display(key) != nil else { select(key); return }
        var m = multi
        if m.isEmpty, let s = selected ?? roster.displays.first?.key, roster.display(s) != nil { m = [s] }
        if let i = m.firstIndex(of: key) { m.remove(at: i) } else { m.append(key) }
        if m.count < 2 {
            multi = []
            selected = m.first ?? key
        } else {
            multi = m
        }
    }

    /// "Span These Displays": the multi-selection becomes one span group (in the roster's order);
    /// the first stays selected, so the span's rows show.
    func spanSelected() {
        let order = DisplayRoster.shared.displays.map(\.key)
        let keys = multi.sorted { (order.firstIndex(of: $0) ?? 0) < (order.firstIndex(of: $1) ?? 0) }
        guard keys.count >= 2 else { return }
        createSpan(keys)
        multi = []
        selected = keys.first
    }

    /// The Displays pane went away (or Settings closed): the lines down, the map fresh next time.
    func paneDisappeared() {
        closeArrangement()
        if selected != nil { selected = nil }
        if !multi.isEmpty { multi = [] }
        if moreOpen { moreOpen = false }
        if revealedSetup != nil { revealedSetup = nil }
    }

    /// Displays DotStudio remembers that aren't connected, the most recently seen first.
    var remembered: [KnownDisplay] {
        let connected = Set(DisplayRoster.shared.displays.map(\.key))
        return (model?.library.knownDisplays ?? []).filter { !connected.contains($0.key) }
            .sorted { ($0.seen ?? 0, $0.key) > ($1.seen ?? 0, $1.key) }
    }

    /// A display's own settings (connected or remembered).
    func ownSettings(_ key: String) -> DisplayOverrides { model?.library.ownSettings(key) ?? DisplayOverrides() }

    // MARK: Spans (#5)

    /// One picture across these connected displays (each leaves any other span; its own settings
    /// stay with it). Returns the new group's id.
    @discardableResult
    func createSpan(_ keys: [String]) -> UUID? {
        var id: UUID?
        Breadcrumbs.note("displays: span \(keys.count) displays")
        edit { id = $0.span(keys) }
        return id
    }

    /// Change one span group of the current setup.
    func updateSpan(_ id: UUID, _ change: (inout SpanGroup) -> Void) {
        edit { s in
            guard let i = s.spans.firstIndex(where: { $0.id == id }) else { return }
            change(&s.spans[i])
        }
    }

    /// Unlink: every member plays on its own again (its own settings, else the same as the others).
    func unlinkSpan(_ id: UUID) {
        if arranging == id { closeArrangement() }
        edit { s in
            guard let g = s.spans.first(where: { $0.id == id }) else { return }
            for m in g.members { s.removeFromSpan(m.key) }
        }
    }

    /// The connected displays as the span solver sees them, in the roster's order. Shots' made-up
    /// displays get made-up geometry beside the real ones (the LG a 27" 4K; the DELL with no EDID
    /// size, so its size is estimated).
    var spanDisplays: [SpanDisplay] {
        let roster = DisplayRoster.shared.displays
        let real = SpanDisplay.current()
        var out: [SpanDisplay] = []
        var right = real.map(\.frame.maxX).max() ?? 0
        let top = real.first(where: \.isMain)?.frame.maxY ?? real.first?.frame.maxY ?? 900
        for d in roster {
            if let r = real.first(where: { $0.key == d.key }) { out.append(r); continue }
            let lg = d.key == DisplayRoster.demoDisplay.key
            let pts = lg ? CGSize(width: 2560, height: 1440) : CGSize(width: 1920, height: 1080)
            out.append(SpanDisplay(key: d.key, frame: CGRect(x: right, y: top - pts.height, width: pts.width, height: pts.height),
                                   pixels: CGSize(width: pts.width * 2, height: pts.height * 2), scale: 2,
                                   physicalMM: lg ? CGSize(width: 597, height: 336) : .zero, name: d.name))
            right += pts.width
        }
        return out
    }

    // MARK: Arranging a span (#5): the alignment lines on the real displays

    /// The span group being arranged right now (lines up), if any.
    @Published private(set) var arranging: UUID?
    private var alignment: SpanAlignmentWindows?
    private var lingerTimer: Timer?
    /// How long the lines stay after the last edit before they fade.
    static let linger: TimeInterval = 1.5

    /// A drag in progress: the real displays follow `group` — the wallpaper's slices and the
    /// alignment lines — before anything is saved.
    func previewArrangement(_ group: SpanGroup) { arrangement(group, live: true) }

    /// An edit made (a drop, Size, Bezel gap, Reset to macOS Arrangement): the wallpaper plays it
    /// as saved; the lines show it, then fade `linger` seconds later.
    func showArrangement(_ group: SpanGroup) { arrangement(group, live: false) }

    private func arrangement(_ group: SpanGroup, live: Bool) {
        WallpaperController.shared.previewSpan(live ? group : nil)
        let displays = spanDisplays
        guard let layout = SpanGeometry.solve(group, displays: displays) else { closeArrangement(); return }
        arranging = group.id
        let numbers = Dictionary(DisplayRoster.shared.displays.enumerated().map { ($1.key, $0 + 1) }, uniquingKeysWith: { a, _ in a })
        if alignment == nil { alignment = SpanAlignmentWindows() }
        alignment?.show(layout, numbers: numbers, names: Dictionary(displays.map { ($0.key, $0.name ?? "Display") },
                                                                     uniquingKeysWith: { a, _ in a }))
        lingerTimer?.invalidate()
        lingerTimer = nil
        // A drag held still keeps its lines: they fade only after the drop (a fade mid-drag would
        // leave the wallpaper on an unsaved preview with nothing up to take it down).
        guard !live else { return }
        lingerTimer = Timer.scheduledTimer(withTimeInterval: Self.linger, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.fadeArrangement() }
        }
    }

    /// The lines fade out and close (only after a saved edit: a live drag never schedules it).
    private func fadeArrangement() {
        lingerTimer?.invalidate()
        lingerTimer = nil
        guard let a = alignment else { arranging = nil; return }
        alignment = nil
        arranging = nil
        a.fadeOut()
    }

    /// Everything down at once: the lines, the timer, the wallpaper's preview. The preview is
    /// cleared even with no lines up (previewSpan(nil) is a no-op when none is showing).
    func closeArrangement() {
        lingerTimer?.invalidate()
        lingerTimer = nil
        WallpaperController.shared.previewSpan(nil)
        guard arranging != nil || alignment != nil else { return }
        arranging = nil
        alignment?.close()
        alignment = nil
    }

    /// Alignment windows up now, of every SpanAlignmentWindows (self-tests and shots read it).
    var alignmentWindowCount: Int { SpanAlignmentWindows.live }
    /// The alignment lines drawn on each display now (key → line count), for checks.
    var alignmentSummary: [String: Int] { alignment?.summary ?? [:] }

    func rename(_ id: UUID, to name: String) {
        guard let model, var setups = model.library.displaySetups, let i = setups.firstIndex(where: { $0.id == id }) else { return }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        setups[i].name = n.isEmpty || n == setups[i].autoName ? nil : String(n.prefix(60))
        model.library.displaySetups = setups
        model.save()
    }

    /// Forget a saved setup (never the current one: it would only be made again). Returns it and
    /// where it was, for Undo.
    @discardableResult
    func delete(_ id: UUID) -> (setup: DisplaySetup, index: Int)? {
        guard let model, id != current?.id, var setups = model.library.displaySetups,
              let i = setups.firstIndex(where: { $0.id == id }) else { return nil }
        Breadcrumbs.note("displays: delete a setup")
        let gone = setups.remove(at: i)
        if revealedSetup == id { revealedSetup = nil }
        model.library.displaySetups = setups
        model.save()
        return (gone, i)
    }

    /// Undo a delete: the setup back where it was (unless one for the same displays exists again).
    func restore(_ setup: DisplaySetup, at index: Int) {
        guard let model else { return }
        var setups = model.library.displaySetups ?? []
        guard !setups.contains(where: { $0.id == setup.id || $0.displays == setup.displays }) else { return }
        setups.insert(setup, at: min(max(index, 0), setups.count))
        model.library.displaySetups = setups
        model.save()
    }

    /// The saved setup whose row is swiped open (its Delete showing), and on which side.
    @Published var revealedSetup: UUID?
    @Published var revealedLeading = false

    var newDisplayPolicy: DisplayPrefs.NewDisplay {
        model?.library.displayPrefsOrDefault.newDisplay ?? .ask
    }

    func setNewDisplayPolicy(_ p: DisplayPrefs.NewDisplay) {
        guard let model else { return }
        model.library.updateDisplayPrefs {
            $0.newDisplay = p
            if p != .ask { $0.pending = [:] }
        }
        model.save()
        updateNewDisplay()
    }

    // MARK: A new display

    enum Answer { case setUp, sameAsOthers, notNow }

    /// The card's buttons. Set Up: the setup guide (Guide Me) for that display. Use Same as Others:
    /// it plays the default (any override it had goes) — the Screensaver card keeps saying where
    /// DotStudio isn't the screensaver yet. Not Now: never asked again for that display.
    func answer(_ a: Answer, for display: DisplayInfo) {
        guard let model else { return }
        Breadcrumbs.note("new display \(display.shortName): \(a)")
        model.library.updateDisplayPrefs { $0.answer(display.key, notNow: a == .notNow) }
        model.save()
        switch a {
        case .setUp:
            MainActor.assumeIsolated { SetupGuidePanel.shared.show(model: model, on: display.key) }
        case .sameAsOthers:
            if !ownSettings(display.key).isEmpty { reset(display.key) }
            if current?.span(containing: display.key) != nil { edit { $0.setState(display.key, .default) } }
        case .notNow:
            break
        }
        updateNewDisplay()
    }

    /// The first connected display waiting for an answer whose screensaver isn't DotStudio. One
    /// that already shows DotStudio needs nothing: its question is dropped quietly.
    private func updateNewDisplay() {
        guard let model else { return }
        let prefs = model.library.displayPrefsOrDefault
        var next: DisplayInfo?
        if prefs.newDisplay == .ask, !prefs.pending.isEmpty {
            for d in DisplayRoster.shared.displays where prefs.pending[d.key] != nil {
                if let chosen = chosenMap?[d.key], chosen {
                    model.library.updateDisplayPrefs { $0.answer(d.key, notNow: false) }
                    model.save()
                    continue
                }
                next = d
                break
            }
        }
        if next != newDisplay { newDisplay = next }
    }

    // MARK: Is DotStudio the screensaver there?

    /// Display key → DotStudio is its screensaver (its current Space); nil = can't tell.
    private var chosenMap: [String: Bool]?

    /// Re-read macOS's per-display choice (off the main thread; best effort).
    func refreshChosen() {
        if let demo = demoChosen { applyChosen(demo); return }
        guard !OffscreenCapture.isActive, !DemoHooks.isActive else { return }
        chosenTask?.cancel()
        let keys = DisplayRoster.shared.displays.map(\.key)
        chosenTask = Task { @MainActor [weak self] in      // (applyChosen can edit and save the library)
            let map = await Task.detached(priority: .utility) { Self.readChosen(keys: keys) }.value
            guard let self, !Task.isCancelled else { return }
            self.applyChosen(map)
        }
    }

    private func applyChosen(_ map: [String: Bool]?) {
        chosenMap = map
        let next = Set((map ?? [:]).filter { !$0.value }.keys)
        if next != notChosen { notChosen = next }
        updateNewDisplay()
    }

    /// From the wallpaper store (read-only): per connected display UUID; a "#2" key shares its
    /// twin's answer (macOS can't tell identical monitors apart either).
    static func readChosen(keys: [String]) -> [String: Bool]? {
        guard let data = try? Data(contentsOf: WallpaperStoreReader.indexURL) else { return nil }
        let displays = Installer.connectedDisplays()
        guard !displays.isEmpty, let r = WallpaperStoreReader.resolve(indexData: data, displays: displays),
              r.perDisplay.count == displays.count else { return nil }
        var byUUID: [String: Bool] = [:]
        for (d, ours) in zip(displays, r.perDisplay) { byUUID[d.uuid] = ours }
        var out: [String: Bool] = [:]
        for k in keys {
            let uuid = String(k.split(separator: "#").first ?? Substring(k))
            if let v = byUUID[uuid] { out[k] = v }
        }
        return out
    }

    /// Connected displays without DotStudio as their screensaver, by name — said only while it IS
    /// the screensaver somewhere (otherwise the card's own setup status says it).
    var notChosenNames: [String] {
        let all = DisplayRoster.shared.displays
        guard all.count > 1 else { return [] }
        let missing = all.filter { notChosen.contains($0.key) }
        guard missing.count < all.count else { return [] }
        return missing.map(\.name)
    }

    // MARK: The note

    private func showSwitchNote(_ text: String) {
        switchNote = text
        noteTimer?.invalidate()
        noteTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.switchNote = nil }
        }
    }

    func dismissSwitchNote() {
        noteTimer?.invalidate()
        switchNote = nil
    }

    // MARK: Identify

    private var identifyWindows: [NSWindow] = []
    private var identifyTimer: Timer?
    /// Windows up right now (self-tests read it; nothing else).
    var identifyCount: Int { identifyWindows.count }

    /// "Identify Displays": a big number and the display's name on each display for a few
    /// seconds — the same numbers as the cards in Settings › Displays.
    func identify(seconds: TimeInterval = 4) {
        closeIdentify()
        let roster = DisplayRoster.shared.displays
        for screen in NSScreen.screens {
            guard let key = DisplayIdentity.key(screen), let i = roster.firstIndex(where: { $0.key == key }) else { continue }
            let w = IdentifyWindow(screen: screen, number: i + 1, name: roster[i].name)
            if !OffscreenCapture.isActive { w.orderFrontRegardless() }
            identifyWindows.append(w)
        }
        identifyTimer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeIdentify() }
        }
    }

    func closeIdentify() {
        identifyTimer?.invalidate()
        identifyTimer = nil
        identifyWindows.forEach { $0.orderOut(nil); $0.close() }
        identifyWindows = []
    }

    // MARK: Shots

    /// Pretend the per-display screensaver choice (nil: read it again).
    func setDemo(chosen: [String: Bool]?) {
        demoChosen = chosen
        applyChosen(chosen)
    }

    func setDemo(switchNote: String?) { self.switchNote = switchNote }

    /// Shots: forget the last set, so the next sync starts fresh.
    func resetForDemo() {
        closeArrangement()
        selected = nil
        multi = []
        moreOpen = false
        revealedSetup = nil
        lastKeys = nil
        switchNote = nil
        demoChosen = nil
        chosenMap = nil
        notChosen = []
        newDisplay = nil
    }
}

/// The big number on one display (Identify Displays): never key, never clickable.
private final class IdentifyWindow: NSPanel {
    init(screen: NSScreen, number: Int, name: String) {
        let size = CGSize(width: 360, height: 260)
        let f = screen.frame
        let origin = CGPoint(x: f.midX - size.width / 2, y: f.midY - size.height / 2)
        super.init(contentRect: CGRect(origin: origin, size: size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .statusBar
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        title = "DotStudio Identify \(number)"
        contentView = NSHostingView(rootView: IdentifyBadge(number: number, name: name).frame(width: size.width, height: size.height))
    }
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// The number and name, as on the Displays cards.
struct IdentifyBadge: View {
    let number: Int
    let name: String
    var body: some View {
        VStack(spacing: 8) {
            Text("\(number)")
                .font(.system(size: 120, weight: .bold, design: .rounded))
                .monospacedDigit()
            Text(name)
                .font(.system(size: 20, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .foregroundStyle(.white)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.black.opacity(0.72)))
    }
}
