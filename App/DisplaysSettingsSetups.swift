//  DisplaysSettingsSetups.swift — Settings › Displays: when a new display connects, and the saved
//  combinations of displays.

import AppKit
import SwiftUI

/// When a new display connects, and every saved combination of displays. A setup that isn't in
/// use is deleted by swiping its row (either way, on a trackpad: Delete shows on the side it
/// uncovers — tap it, or swipe all the way) or from its context menu (Delete…, confirmed); a
/// delete can be undone for a few seconds. Clicking a row does nothing; Rename… is in the menu.
struct SetupsSection: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    let current: DisplaySetup?
    @State private var undo: (setup: DisplaySetup, index: Int)?

    var body: some View {
        Section {
            LabeledContent("When a new display connects") {
                SettingsPopUp(title: "When a new display connects",
                              selection: Binding(get: { center.newDisplayPolicy }, set: { center.setNewDisplayPolicy($0) }),
                              options: [("Ask", DisplayPrefs.NewDisplay.ask), ("Use Same as Others", .same),
                                        ("Do Nothing", .nothing)])
            }
            ForEach(center.setups) { s in
                SetupRow(setup: s, isCurrent: s.id == current?.id) {
                    if let gone = center.delete(s.id) { withAnimation(.easeOut(duration: 0.2)) { undo = gone } }
                }
            }
            if let u = undo {
                HStack(spacing: Space.s) {
                    Text("Deleted “\(u.setup.title)”").settingsText(.callout).foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: Space.s)
                    Button(scaled: "Undo") {
                        center.restore(u.setup, at: u.index)
                        withAnimation(.easeOut(duration: 0.2)) { undo = nil }
                    }
                    .fixedSize()
                }
                .task(id: u.setup.id) {
                    try? await Task.sleep(nanoseconds: 6_000_000_000)
                    if undo?.setup.id == u.setup.id { withAnimation(.easeOut(duration: 0.2)) { undo = nil } }
                }
            }
        } header: {
            SettingsHeader("Setups")
        }
    }
}

/// One saved setup: its name and what it is. Swipe to delete (not the one in use); a context
/// menu with Rename… and Delete…. A click does nothing.
private struct SetupRow: View {
    @ObservedObject private var center = DisplaySetupCenter.shared
    @Environment(\.consoleSettings) private var console
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let setup: DisplaySetup
    let isCurrent: Bool
    /// Delete now (Undo follows).
    let delete: () -> Void
    @State private var confirmDelete = false
    @State private var renaming = false
    @State private var text = ""
    @FocusState private var focused: Bool
    /// The swipe under way (points, + = the row moves right); nil = none.
    @State private var swipe: CGFloat?

    @ScaledLength(relativeTo: .body) private var revealWidth: CGFloat = 76
    /// A swipe this long deletes on release, without the tap.
    private var fullSwipe: CGFloat { revealWidth * 2.6 }

    private var revealed: Bool { center.revealedSetup == setup.id }
    /// Where the row sits now.
    private var offset: CGFloat {
        if let swipe { return swipe }
        return revealed ? (center.revealedLeading ? revealWidth : -revealWidth) : 0
    }

    var body: some View {
        let x = offset
        content
            // Uncovering the leading edge pushes the row along; the trailing Delete covers the
            // row's end instead, so the name always reads from its start.
            .offset(x: max(x, 0))
            .padding(.trailing, max(-x, 0))
            .frame(maxWidth: .infinity, alignment: .leading)
            // The red Delete in the room the row uncovers (it never takes part in the layout).
            .overlay(alignment: x >= 0 ? .leading : .trailing) {
                if x != 0 {
                    Button { delete() } label: {
                        Text("Delete")
                            .settingsText(.bodyEmphasis)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .fixedSize()
                            .frame(width: abs(x))
                            .frame(maxHeight: .infinity)
                            .background(Color.red)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Delete \(setup.title)")
                }
            }
            .clipped()
        .background(SwipeCatcher(enabled: !isCurrent && !renaming, changed: { t in
            swipe = clamp(base + t)
        }, ended: { t in
            let end = clamp(base + t)
            swipe = nil
            withAnimation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion)) {
                if abs(end) >= fullSwipe {
                    center.revealedSetup = nil
                    delete()
                } else if abs(end) >= revealWidth / 2 {
                    center.revealedLeading = end > 0
                    center.revealedSetup = setup.id
                } else if revealed {
                    center.revealedSetup = nil
                }
            }
        }))
        .contextMenu {
            Button("Rename…") { startRename() }
            Button("Delete…", role: .destructive) { confirmDelete = true }
                .disabled(isCurrent)
        }
        .confirmationDialog("Delete “\(setup.title)”?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) { Motion.run { delete() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its arrangement and spans are removed. The displays keep their own settings.")
        }
        .accessibilityAction(named: "Rename") { startRename() }
        .accessibilityActions {
            if !isCurrent { Button("Delete") { confirmDelete = true } }
        }
    }

    /// The row's offset before this swipe.
    private var base: CGFloat { revealed ? (center.revealedLeading ? revealWidth : -revealWidth) : 0 }

    private func clamp(_ v: CGFloat) -> CGFloat { min(max(v, -fullSwipe * 1.1), fullSwipe * 1.1) }

    private var content: some View {
        HStack(alignment: .center, spacing: Space.s) {
            VStack(alignment: .leading, spacing: 2) {
                if renaming {
                    TextField("Name", text: $text, prompt: Text(setup.autoName))
                        .textFieldStyle(.roundedBorder)
                        .labelsHidden()
                        .focused($focused)
                        .onSubmit(commit)
                        .onExitCommand { renaming = false }
                        .onChange(of: focused) { _, f in if !f { commit() } }
                        .accessibilityLabel("Setup name")
                } else {
                    Text(setup.title).lineLimit(1)
                }
                Text(detail).settingsText(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())
        // A click closes a row swiped open; otherwise it does nothing.
        .onTapGesture { if revealed { withAnimation(Motion.pick(Motion.snappy, reduceMotion: reduceMotion)) { center.revealedSetup = nil } } }
    }

    private var detail: String {
        let n = setup.displays.count, k = setup.spans.count
        var what = "\(n) display\(n == 1 ? "" : "s")"
        if k > 0 { what += k == 1 ? " · 1 span" : " · \(k) spans" }
        return isCurrent ? "In use · " + what : what
    }

    private func startRename() {
        text = setup.name ?? ""
        renaming = true
        DispatchQueue.main.async { focused = true }
    }

    private func commit() {
        guard renaming else { return }
        renaming = false
        guard text != (setup.name ?? "") else { return }
        center.rename(setup.id, to: text)
    }
}

/// A trackpad's horizontal two-finger swipe over the view it backs (either way), reported as the
/// distance the fingers moved (+ = right, whatever the scroll direction setting). Vertical
/// scrolls, mice and wheels pass through untouched. A local event monitor, live while the view
/// is in a window — the Form isn't a List (and Console's isn't a table), so `.swipeActions`
/// can't serve here.
private struct SwipeCatcher: NSViewRepresentable {
    var enabled: Bool
    var changed: (CGFloat) -> Void
    var ended: (CGFloat) -> Void

    func makeNSView(context: Context) -> CatcherView { CatcherView() }

    func updateNSView(_ v: CatcherView, context: Context) {
        v.enabled = enabled
        v.changed = changed
        v.ended = ended
    }

    final class CatcherView: NSView {
        var enabled = true
        var changed: (CGFloat) -> Void = { _ in }
        var ended: (CGFloat) -> Void = { _ in }
        private var monitor: Any?
        /// nil: not deciding; false: this gesture is vertical (ignored); true: ours.
        private var mine: Bool?
        private var total: CGFloat = 0
        private var swallowMomentum = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }   // never takes a click

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
                guard let self else { return e }
                return self.handle(e) ? nil : e
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }

        /// True: the event is ours (swallowed).
        private func handle(_ e: NSEvent) -> Bool {
            if !e.momentumPhase.isEmpty { return swallowMomentum }
            guard e.hasPreciseScrollingDeltas, e.window === window else { return false }
            let dx = e.isDirectionInvertedFromDevice ? e.scrollingDeltaX : -e.scrollingDeltaX
            if e.phase.contains(.began) {
                swallowMomentum = false
                total = 0
                let p = convert(e.locationInWindow, from: nil)
                mine = enabled && bounds.contains(p) ? nil : false
                return false
            }
            guard mine != false else { return false }
            if e.phase.contains(.changed) {
                if mine == nil {
                    guard abs(e.scrollingDeltaX) + abs(e.scrollingDeltaY) > 0.5 else { return false }
                    mine = abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) * 1.5
                    guard mine == true else { return false }
                }
                total += dx
                changed(total)
                return true
            }
            if e.phase.contains(.ended) || e.phase.contains(.cancelled) {
                let was = mine == true
                mine = false
                if was { swallowMomentum = true; ended(total) }
                return was
            }
            return mine == true
        }
    }
}
