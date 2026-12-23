//  WhatsNew.swift — what to show at launch after an update, once (a pure function, self-tested),
//  and the main window's state for the sheet (WhatsNew.Center). Changelog.swift parses the
//  notes; ChangelogViews.swift draws them.
//
//  The once-only rule (WhatsNew.decide):
//    • The running version is newer than `changelogSeenVersion` and the changelog has an entry
//      for it → the entries after the seen version up to the running one, newest first.
//      When that's only the running version's, the release before it follows under "Earlier".
//    • Nothing seen yet: a fresh install (onboarding never finished) records the version and
//      shows nothing — onboarding covers the first run; an existing user (onboarding done, from
//      before this feature) gets the running version's entry.
//    • Seen ≥ running (same version, a downgrade): nothing, and the record never goes down.
//  It's recorded only once the sheet is actually up, so a launch hidden in the menu bar at
//  login (no window) shows it the next time the window opens. Never in a headless run, a demo
//  run or a local (dev) build — those share the real app's defaults; DEBUG hooks below.
//
//  DEBUG / test hooks:
//    DOTSTUDIO_WHATSNEW_SELFTEST=1         parser + decision + a temp defaults suite round
//                                          trip, printed as ok/FAIL lines, then exits
//    DOTSTUDIO_WHATSNEW_DEFAULTS=<suite>   read/write the seen version in that defaults suite
//                                          (never the app's own), and allow a local build
//    DOTSTUDIO_WHATSNEW_VERSION=1.6.8      pretend to be that version (Settings' "installed" too)

import Foundation
import SwiftUI

// MARK: - What's New

enum WhatsNew {
    static let seenKey = "changelogSeenVersion"
    /// A long gap (an update after months away) shows this many at most; the rest are in Settings.
    static let maxShown = 6

    struct Decision: Equatable {
        /// Newest first; empty = show nothing.
        var show: [Changelog.Release] = []
        /// One release to show: the one before it, under it (a small update right after a big one
        /// still tells of the big one). Several already reach back.
        var earlier: Changelog.Release?
        /// Write this as the seen version now (fresh install, nothing to show); a shown sheet
        /// records `running` as it appears.
        var recordNow: String?
    }

    /// The pure rule (see the file header).
    static func decide(running: String, seen: String?, priorUse: Bool, changelog: Changelog) -> Decision {
        guard AppVersion.isValid(running) else { return Decision() }
        guard let seen, AppVersion.isValid(seen) else {
            // Nothing recorded yet.
            guard priorUse, let entry = changelog.release(for: running), !entry.isEmpty else {
                return Decision(recordNow: running)
            }
            return Decision(show: [entry], earlier: changelog.release(before: running))
        }
        guard AppVersion.compare(running, seen) == .orderedDescending else { return Decision() }
        guard changelog.release(for: running) != nil else { return Decision(recordNow: running) }
        let since = changelog.releases.filter {
            AppVersion.compare($0.version, seen) == .orderedDescending
                && AppVersion.compare($0.version, running) != .orderedDescending
                && !$0.isEmpty
        }
        guard !since.isEmpty else { return Decision(recordNow: running) }
        return Decision(show: Array(since.prefix(maxShown)), earlier: since.count == 1 ? changelog.release(before: since[0].version) : nil)
    }

    /// Where the seen version is kept: the app's defaults, or DOTSTUDIO_WHATSNEW_DEFAULTS' suite.
    static let testSuite = ProcessInfo.processInfo.environment["DOTSTUDIO_WHATSNEW_DEFAULTS"]
    static var defaults: UserDefaults { testSuite.flatMap(UserDefaults.init(suiteName:)) ?? .standard }

    /// Raising only: a downgrade or an older dev build never lowers it.
    static func record(_ version: String, in d: UserDefaults) {
        if let seen = d.string(forKey: seenKey), AppVersion.isValid(seen),
           AppVersion.compare(version, seen) != .orderedDescending { return }
        d.set(version, forKey: seenKey)
    }

    /// The launch can show it at all: not a render, probe or demo run, and not a local build
    /// (they share the real app's defaults) unless a test suite is set.
    static var allowedThisRun: Bool {
        !Appearance.isHeadlessRun && !DemoHooks.isActive
            && (!UpdateController.isLocalBuild || testSuite != nil)
            && ProcessInfo.processInfo.environment["DOTSTUDIO_WHATSNEW_SELFTEST"] == nil
    }

    /// The main window's What's New state: decided once per launch, presented by ContentView
    /// when the window is free (no onboarding, Settings or alert), recorded once it's up.
    final class Center: ObservableObject {
        static let shared = Center()
        /// The releases to show (newest first). Kept after the sheet closes, so it doesn't
        /// empty while it animates away.
        @Published private(set) var releases: [Changelog.Release] = []
        /// The one before them, when there's only one to show.
        @Published private(set) var earlier: Changelog.Release?
        /// The sheet is waiting to be shown (or up).
        @Published private(set) var isPending = false
        /// Settings › Updates should scroll to the release notes as it opens ("See All Updates").
        @Published var scrollToReleaseNotes = false
        private var decided = false

        /// Once per launch, from the main window as it appears. `priorUse`: DotStudio was set up
        /// before this launch (onboarding finished or skipped).
        func decideIfNeeded(priorUse: Bool) {
            guard !decided, WhatsNew.allowedThisRun else { return }
            decided = true
            let d = WhatsNew.defaults
            let decision = WhatsNew.decide(running: AppVersion.running, seen: d.string(forKey: WhatsNew.seenKey),
                                           priorUse: priorUse, changelog: .bundled)
            if let v = decision.recordNow { WhatsNew.record(v, in: d) }
            if !decision.show.isEmpty {
                releases = decision.show
                earlier = decision.earlier
                isPending = true
            }
        }

        /// The sheet is up: recorded, so it won't come back on a later launch.
        func markShown() { WhatsNew.record(AppVersion.running, in: WhatsNew.defaults) }

        func dismiss() { if isPending { isPending = false } }

        /// "See All Updates": close the sheet, then Settings › Updates at the release notes
        /// (after the sheet has gone — one sheet at a time on the window).
        func showAllUpdates(model: AppModel) {
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.scrollToReleaseNotes = true
                model.openSettings(.updates)
            }
        }
    }
}

// MARK: - Self-test

extension WhatsNew {
    /// DOTSTUDIO_WHATSNEW_SELFTEST=1: parser, the decision table, and recording in a throwaway
    /// defaults suite (removed after). Prints ok/FAIL lines; exits 0 when all pass.
    static func runSelfTestIfRequested() {
        guard ProcessInfo.processInfo.environment["DOTSTUDIO_WHATSNEW_SELFTEST"] != nil else { return }
        var failures = 0
        func check(_ ok: Bool, _ what: String) {
            print("\(ok ? "ok  " : "FAIL") \(what)")
            if !ok { failures += 1 }
        }

        // Parser: the bundled file
        let bundled = Changelog.bundled
        check(bundled.releases.count >= 10, "bundled CHANGELOG.md parses (\(bundled.releases.count) releases)")
        if let top = bundled.releases.first {
            check(!top.title.isEmpty && !top.sections.isEmpty, "newest release has a title and sections (\(top.label) — \(top.title))")
        }
        let versions = bundled.releases.map(\.version)
        check(zip(versions, versions.dropFirst()).allSatisfy { AppVersion.compare($0, $1) == .orderedDescending },
              "bundled releases are newest first, no duplicates")
        if let r168 = bundled.release(for: "1.6.8"), let new = r168.sections.first(where: { $0.heading == "New" }) {
            let nested = new.items.first { !$0.children.isEmpty }
            check(nested?.children.count == 4, "1.6.8 › New has a bullet with 4 nested bullets")
            check(new.items.first?.text.hasSuffix("on battery up to 120 fps too.") == true, "wrapped lines join their bullet")
        } else { check(false, "1.6.8 › New found") }
        if let old = bundled.releases.last {
            check(old.label == "1.1.2 and earlier" && old.title.isEmpty, "\"1.1.2 and earlier\" keeps its words in the label")
            check(old.sections.first?.items.first?.kind == .paragraph, "prose under a release is a paragraph")
        }
        if let r130 = bundled.release(for: "1.3.0") {
            check(r130.sections.last?.items.last?.kind == .note, "1.3.0 ends with a > note")
        }
        if let r113 = bundled.release(for: "1.1.3") {
            check(r113.sections.count == 1 && r113.sections[0].heading == nil && r113.sections[0].items.count == 3,
                  "1.1.3: bullets with no section heading")
        }

        // Parser: format drift
        let drift = Changelog.parse("""
        # Changelog
        ## [Unreleased]
        - not shipped yet
        ## [2.0.0] - 2026-12-01
        ### Whatever This Is
        * star bullet
            * deep child
        1. numbered
        ## v1.9.0: Colon title (2026-11-30)
        Some prose
        that wraps.
        #### Tiny
        - x
        ##
        ## 1.8.0 — Empty
        """)
        check(drift.releases.map(\.version) == ["2.0.0", "1.9.0", "1.8.0"], "skips Unreleased; brackets, v-prefix, colon")
        check(drift.releases.first?.date == "2026-12-01" && drift.releases[1].date == "2026-11-30", "dates from headings")
        check(drift.releases[1].title == "Colon title", "title after a colon, date removed")
        check(drift.releases.first?.sections.first?.heading == "Whatever This Is", "unknown section heading kept")
        check(drift.releases.first?.sections.first?.items.count == 2
              && drift.releases.first?.sections.first?.items.first?.children.count == 1, "star bullets, nesting, numbered")
        check(drift.releases[1].sections.first?.items.first?.text == "Some prose that wraps.", "prose lines join")
        check(drift.releases[2].isEmpty && drift.releases[2].title == "Empty", "an empty release keeps its title")

        // Media lines: kept on the release, never an item; mapped to a bundled film or nothing
        if let r170 = bundled.release(for: "1.7.0") {
            check(r170.media == Changelog.Media(alt: "Middle-Aged Engineering, assembled",
                                                url: "https://dotstudio.davidlam.online/media/whatsnew/1.7.0.webp"),
                  "1.7.0's media line parses (alt + URL)")
            func texts(_ items: [Changelog.Item]) -> [String] { items.flatMap { [$0.text] + texts($0.children) } }
            check(!r170.sections.flatMap { texts($0.items) }.contains { $0.contains("![") || $0.contains("whatsnew") },
                  "the media line isn't shown as a bullet or prose")
            check(r170.sections.first?.heading == "New", "1.7.0 still opens on New (no heading-less section for the image)")
            check(WhatsNewClip.filmName(for: r170, dark: true) == "whatsnew-1.7.0-retro-dark"
                  && WhatsNewClip.filmName(for: r170, dark: false) == "whatsnew-1.7.0-retro-light", "1.7.0 → whatsnew-1.7.0-retro-light/-dark")
            for dark in [false, true] {
                let name = WhatsNewClip.filmName(for: r170, dark: dark) ?? "?"
                check(Bundle.main.url(forResource: name, withExtension: "jpg") != nil
                      && Bundle.main.url(forResource: name, withExtension: "mov") != nil, "\(name).mov + .jpg are bundled")
            }
        } else { check(false, "1.7.0 found") }
        if let r191 = bundled.release(for: "1.9.1") {
            let name = WhatsNewClip.filmName(for: r191, dark: false) ?? "?"
            check(name == "whatsnew-1.9.1-notch" && WhatsNewClip.filmName(for: r191, dark: true) == name
                  && Bundle.main.url(forResource: name, withExtension: "jpg") != nil
                  && Bundle.main.url(forResource: name, withExtension: "mov") != nil, "1.9.1 → \(name).mov + .jpg, in light and dark")
        } else { check(false, "1.9.1 found") }
        for version in ["1.9.0", "1.8.0"] {
            guard let r = bundled.release(for: version) else { check(false, "\(version) found"); continue }
            for dark in [false, true] {
                let name = WhatsNewClip.filmName(for: r, dark: dark) ?? "?"
                check(name == "whatsnew-1.9.0-lyrics-\(dark ? "dark" : "light")"
                      && Bundle.main.url(forResource: name, withExtension: "jpg") != nil
                      && Bundle.main.url(forResource: name, withExtension: "mov") != nil, "\(version) → \(name).mov + .jpg are bundled")
            }
        }
        check(bundled.releases.allSatisfy { $0.media == nil || WhatsNewClip.film(for: $0.media) != nil },
              "every bundled media line maps to a bundled film")
        if let r168 = bundled.release(for: "1.6.8") {
            check(r168.media == nil && WhatsNewClip.filmName(for: r168, dark: false) == nil, "no media line → no clip")
        }
        let pictures = Changelog.parse("""
        ## 3.0.0 — Pictures
        ![Some clip](https://example.com/media/whatsnew/9.9.9.webp)
        ### New
        - a bullet
        ![Second](media/whatsnew/1.7.0.webp)
        - another
        ## 2.9.0 — Titled
        ![Titled](<media/whatsnew/1.7.0.webp> "a title")
        - x
        ## 2.8.0 — Not an image
        - ![inline](a.webp) in a bullet stays a bullet

        Text with ![an inline image](b.webp) is prose
        """)
        if pictures.releases.count == 3 {
            let (p3, p2, p1) = (pictures.releases[0], pictures.releases[1], pictures.releases[2])
            check(p3.media?.alt == "Some clip" && p3.sections.count == 1 && p3.sections[0].items.count == 2,
                  "media line under the heading; a later image line dropped, not joined to the bullet")
            check(p3.sections[0].items[0].text == "a bullet", "an image line ends the bullet above it")
            check(WhatsNewClip.film(for: p3.media) == nil, "unknown whatsnew/<version> → no clip")
            check(p2.media?.url == "media/whatsnew/1.7.0.webp" && WhatsNewClip.film(for: p2.media) == "whatsnew-1.7.0-retro",
                  "<url> \"title\" form; a relative URL maps too")
            check(p1.media == nil && p1.sections.first?.items.count == 2, "inline images stay in their text")
        } else { check(false, "media fixture parses (\(pictures.releases.count) releases)") }
        check(WhatsNewClip.film(for: Changelog.Media(alt: "", url: "https://x.example/media/1.7.0.webp")) == nil,
              "not under whatsnew/ → no clip")
        check(WhatsNewClip.film(for: nil) == nil, "no media → no clip")

        // Versions
        check(AppVersion.compare("1.6.10", "1.6.9") == .orderedDescending, "1.6.10 > 1.6.9")
        check(AppVersion.compare("1.7", "1.7.0") == .orderedSame, "1.7 == 1.7.0")
        check(AppVersion.compare("v1.5.0-beta.1", "1.5.0") == .orderedSame, "beta suffix ignored")

        // Decisions
        let log = Changelog.parse("""
        ## 1.6.9 — Nine
        - a
        ## 1.6.8 — Eight
        - b
        ## 1.6.7 — Seven
        - c
        ## 1.6.6 — Six
        - d
        ## 1.6.5 — Five
        - e
        """)
        func shown(_ d: Decision) -> [String] { d.show.map(\.version) }
        var d = decide(running: "1.6.9", seen: "1.6.8", priorUse: true, changelog: log)
        check(shown(d) == ["1.6.9"] && d.recordNow == nil, "one version up: that entry")
        check(d.earlier?.version == "1.6.8", "…with the release before it under it")
        d = decide(running: "1.6.9", seen: "1.6.5", priorUse: true, changelog: log)
        check(shown(d) == ["1.6.9", "1.6.8", "1.6.7", "1.6.6"], "skipped versions: every entry since, newest first")
        check(d.earlier == nil, "…and nothing more under them")
        d = decide(running: "1.6.9", seen: "1.6.9", priorUse: true, changelog: log)
        check(d == Decision(), "same version: nothing")
        d = decide(running: "1.6.8", seen: "1.6.9", priorUse: true, changelog: log)
        check(d == Decision(), "downgrade: nothing, nothing recorded")
        d = decide(running: "1.6.9", seen: nil, priorUse: false, changelog: log)
        check(d.show.isEmpty && d.recordNow == "1.6.9", "fresh install: nothing shown, version recorded")
        d = decide(running: "1.6.9", seen: nil, priorUse: true, changelog: log)
        check(shown(d) == ["1.6.9"], "existing user, nothing recorded yet: the running version's entry")
        check(d.earlier?.version == "1.6.8", "…with the release before it under it")
        d = decide(running: "1.6.5", seen: "1.6.4", priorUse: true, changelog: log)
        check(shown(d) == ["1.6.5"] && d.earlier == nil, "the oldest entry has none before it")
        d = decide(running: "1.7.0", seen: "1.6.8", priorUse: true, changelog: log)
        check(d.show.isEmpty && d.recordNow == "1.7.0", "no entry for the running version: nothing, recorded")
        let long = Changelog.parse((0..<12).reversed().map { "## 2.\($0).0 — R\($0)\n- x" }.joined(separator: "\n"))
        d = decide(running: "2.11.0", seen: "1.0.0", priorUse: true, changelog: long)
        check(d.show.count == maxShown && d.show.first?.version == "2.11.0", "a long gap shows the newest \(maxShown)")

        // Recording, in a throwaway suite (never the app's own defaults)
        let suite = "com.davidlam.DotStudio.whatsnew-selftest-\(UUID().uuidString)"
        if let t = UserDefaults(suiteName: suite) {
            record("1.6.8", in: t)
            check(t.string(forKey: seenKey) == "1.6.8", "records the version")
            record("1.6.7", in: t)
            check(t.string(forKey: seenKey) == "1.6.8", "never records a lower version")
            record("1.6.10", in: t)
            check(t.string(forKey: seenKey) == "1.6.10", "raises to a newer one")
            let next = decide(running: "1.6.10", seen: t.string(forKey: seenKey), priorUse: true, changelog: log)
            check(next == Decision(), "after recording, the same version shows nothing (once only)")
            t.removePersistentDomain(forName: suite)
        } else { check(false, "temp defaults suite") }

        print(failures == 0 ? "whatsnew selftest: all passed" : "whatsnew selftest: \(failures) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
