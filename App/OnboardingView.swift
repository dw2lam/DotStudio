//  OnboardingView.swift — first-launch welcome sheet (also Help ▸ Welcome to DotStudio…).
//
//  Five short steps: what DotStudio is, pick a preset or create your own, turn the
//  screensaver on in System Settings (the guided setup: an illustrated walkthrough of System
//  Settings beside a live checklist — SetupGuide*.swift), showing what's playing in Spotify or
//  Apple Music (how it connects, how it's controlled, what stays private), and where to go to
//  keep creating.
//  A wide, landscape sheet sized from the window it sits on: every step has its title and a
//  one-line subtitle centred on top, and its content in one or two columns below, on the
//  sheet's side insets (OnboardingPages.swift); the step dots and buttons are pinned below.
//  ContentView presents it and records completion (`hasCompletedOnboarding`) when the sheet
//  goes away, however that happens.

import SwiftUI

struct OnboardingView: View {
    enum Step: Int, CaseIterable {
        case welcome, pick, enable, music, done
    }

    /// The pick step's two on-screen tabs.
    enum PickMode: String, CaseIterable, Identifiable {
        case presets = "Presets", create = "Create Your Own"
        var id: String { rawValue }
    }

    @EnvironmentObject var model: AppModel
    @Environment(\.layout) private var layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var step: Step
    @State private var forward = true
    @State private var pickMode: PickMode
    /// The style being built in "Create Your Own" (not in the library until Continue).
    @State private var draft = OnboardingView.starterDraft
    @State private var nameEdited = false
    /// Name it was saved under, once "Create & Continue" has added it to the library.
    @State private var createdName: String?
    /// Live Metal hero on the welcome step. Off for offscreen UI shots, where Metal renders black.
    private let livePreview: Bool
    /// Pins the setup status (UI shots only — the real status comes from the model).
    private let statusOverride: Installer.Status?
    /// The guided setup's state: the shared, live one — or a pinned one (UI shots).
    @ObservedObject private var guide: SetupGuideModel
    /// UI shots: the walkthrough held on this step; or its Reduce Motion still cards.
    private let walkthroughStep: Int?
    private let stillWalkthrough: Bool
    /// The presenting window's size: the sheet is sized from it, and never outgrows it (nil:
    /// no window, as in UI shots — the sheet is `size`).
    private let windowSize: CGSize?

    /// The sheet at the default text size with no window to size from (UIShots renders it at
    /// this size).
    static let size = CGSize(width: 980, height: 700)
    /// The sheet's share of the window, and its limits (before text growth).
    static let widthShare: CGFloat = 0.82, heightShare: CGFloat = 0.84
    static let widthRange: ClosedRange<CGFloat> = 900...1240
    static let heightRange: ClosedRange<CGFloat> = 640...880
    /// Room kept between the sheet and the window's edges.
    static let windowMargin: CGFloat = 40
    /// Side inset shared by every step AND the footer, so the content edges, the step dots and
    /// the buttons sit on one grid and don't jump between steps.
    static let inset = Space.grid(10)   // 40

    /// From the window (a share of it, within limits), grown with the text (by half the
    /// text's growth, like component spacing) so bigger text gets a bigger sheet and not only
    /// more scrolling — but never larger than the window allows.
    private var sheetSize: CGSize {
        guard let windowSize, windowSize.width > 0, windowSize.height > 0 else {
            return CGSize(width: max(Self.size.width, layout.scaled(Self.size.width)),
                          height: max(Self.size.height, layout.scaled(Self.size.height)))
        }
        func fit(_ window: CGFloat, _ share: CGFloat, _ range: ClosedRange<CGFloat>) -> CGFloat {
            let base = min(max(window * share, range.lowerBound), range.upperBound)
            return Space.snap(min(max(base, layout.scaled(base)), window - Self.windowMargin))
        }
        return CGSize(width: fit(windowSize.width, Self.widthShare, Self.widthRange),
                      height: fit(windowSize.height, Self.heightShare, Self.heightRange))
    }

    /// The smallest the sheet gets: `size` in UI shots, else exactly `sheetSize` (already
    /// capped to the window).
    private var minSize: CGSize { windowSize == nil ? Self.size : sheetSize }

    /// The sheet's text runs one text size above the app's (up to xxxLarge — the accessibility
    /// sizes are big already), so its few words read easily.
    private static func cardTypeSize(_ size: DynamicTypeSize) -> DynamicTypeSize {
        guard size < .xxxLarge else { return size }
        return DynamicTypeSize.allCases.first { $0 > size } ?? size
    }

    static var starterDraft: Preset {
        var p = Preset(name: "My Risograph")
        p.effects = [EffectInstance(.risograph)]
        return p
    }

    init(initialStep: Step = .welcome, pickMode: PickMode = .presets,
         livePreview: Bool = true, statusOverride: Installer.Status? = nil,
         guide: SetupGuideModel? = nil, walkthroughStep: Int? = nil, stillWalkthrough: Bool = false,
         windowSize: CGSize? = nil) {
        _step = State(initialValue: initialStep)
        _pickMode = State(initialValue: pickMode)
        self.livePreview = livePreview
        self.statusOverride = statusOverride
        _guide = ObservedObject(wrappedValue: guide ?? SetupGuideModel.shared)
        self.walkthroughStep = walkthroughStep
        self.stillWalkthrough = stillWalkthrough
        self.windowSize = windowSize
    }

    private var status: Installer.Status { statusOverride ?? model.setupStatus }

    var body: some View {
        let size = sheetSize, minSize = minSize
        VStack(spacing: 0) {
            ZStack {
                page(step)
                    .id(step)
                    // Reduce Motion: the pages cross-fade instead of sliding.
                    .transition(reduceMotion ? .opacity : .asymmetric(
                        insertion: .offset(x: forward ? 36 : -36).combined(with: .opacity),
                        removal: .offset(x: forward ? -36 : 36).combined(with: .opacity)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()   // the sideways page transition; every page scrolls, so content never overflows

            footer
        }
        // The sheet's own text size, and the layout metrics re-measured for it (the sheet's
        // size, below, follows the app's text size).
        .adaptiveLayout()
        .environment(\.dynamicTypeSize, Self.cardTypeSize(typeSize))
        .frame(minWidth: minSize.width, idealWidth: size.width, maxWidth: size.width,
               minHeight: minSize.height, idealHeight: size.height, maxHeight: size.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .background {
            // Esc closes the whole flow (counts as completed — the Screensaver card still offers setup).
            // Only a key equivalent: not a control anyone can tab to or find with VoiceOver.
            Button("Close") { close() }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .allowsHitTesting(false)
                .focusable(false)
                .accessibilityHidden(true)
        }
        // Errors from inside the sheet (installing the screensaver, importing photos) — the
        // main window's alert would sit behind the sheet. ContentView stands down meanwhile.
        .alert(item: Binding(get: { model.showOnboarding ? model.storeAlert : nil },
                             set: { model.storeAlert = $0 })) { $0.alert }
    }

    @ViewBuilder
    private func page(_ step: Step) -> some View {
        switch step {
        case .welcome: WelcomePage(livePreview: livePreview)
        case .pick: PickPage(mode: $pickMode, draft: $draft, nameEdited: $nameEdited, livePreview: livePreview)
        case .enable: EnablePage(guide: guide, frozenStep: walkthroughStep, forceStill: stillWalkthrough)
        case .music: MusicPage()
        case .done: DonePage(status: status, createdName: createdName, onCreate: openEditor)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: layout.controlGap) {
            StepDots(count: Step.allCases.count, current: step.rawValue)
            Spacer(minLength: layout.itemGap)
            if step == .enable && status != .ready {
                // A link sits apart from the push buttons: two control gaps.
                Button(scaled: "Skip for Now") { guide.commit(); go(to: .music) }
                    .buttonStyle(.link)
                    .padding(.trailing, layout.controlGap)
            }
            if step != .welcome {
                Button(scaled: "Back") { go(to: Step(rawValue: step.rawValue - 1)!) }
                    .adaptiveControlSize(.large)
            }
            primaryButton
        }
        .padding(.horizontal, Self.inset)
        .padding(.vertical, Space.m + Space.xxs)
        .background(alignment: .top) { Divider() }
    }

    @ViewBuilder private var primaryButton: some View {
        switch step {
        case .welcome:
            Button(scaled: "Get Started") { go(to: .pick) }
                .defaultPrimary()
        case .pick:
            if pickMode == .create {
                Button(scaled: createdName == nil ? "Create & Continue" : "Save & Continue") {
                    createdName = model.saveCreated(draft)
                    draft.name = createdName ?? draft.name
                    go(to: .enable)
                }
                .defaultPrimary()
            } else {
                Button(scaled: "Continue") { go(to: .enable) }
                    .defaultPrimary()
            }
        case .enable:
            // Until it's on, the step's own Install / Open button holds the Return key.
            if status == .ready {
                Button(scaled: "Continue") { guide.commit(); go(to: .music) }
                    .defaultPrimary()
            } else {
                Button(scaled: "Continue") { guide.commit(); go(to: .music) }
                    .adaptiveControlSize(.large)
                    .disabled(true)
                    .help("Turn on the screensaver first, or skip for now")
            }
        case .music:
            Button(scaled: "Continue") { go(to: .done) }
                .defaultPrimary()
        case .done:
            Button(scaled: "Start Using DotStudio") { close() }
                .defaultPrimary()
        }
    }

    private func go(to next: Step) {
        // Set the direction first, so the outgoing page's removal transition sees it.
        forward = next.rawValue > step.rawValue
        let animation = Motion.pick(.spring(response: 0.38, dampingFraction: 0.9), reduceMotion: reduceMotion)
        DispatchQueue.main.async {
            withAnimation(animation) { step = next }
        }
    }

    private func close() {
        model.showOnboarding = false   // ContentView's onDismiss records completion
    }

    /// Done step's "keep creating": leave the sheet and land in the full editor —
    /// on the style made here, or on a fresh Look.
    private func openEditor() {
        let made = createdName != nil ? draft.id : nil
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            if let made, model.preset(made) != nil { model.edit(made) } else { model.addPreset() }
        }
    }
}

private extension View {
    func defaultPrimary() -> some View {
        self.buttonStyle(.borderedProminent)
            .adaptiveControlSize(.large)
            .keyboardShortcut(.defaultAction)
    }
}

// MARK: - Step indicator

private struct StepDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: Space.xs) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Color.accentColor : Color.primary.opacity(i < current ? 0.35 : 0.15))
                    .frame(width: i == current ? Space.l : Space.xs, height: Space.xs)
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: current)
        .accessibilityElement()
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}
