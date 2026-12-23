//  Changelog.swift — the release notes, in the app: CHANGELOG.md (the repo's, bundled as a
//  resource by project.yml) parsed into releases.
//
//    • Changelog        — the parsed file: releases newest first, each with its version, title,
//                         optional date and sections of bullets (nested, inline Markdown kept).
//                         Forgiving: unknown headings are just section names, a non-version
//                         "## Unreleased" (or any other) block is skipped, prose and "> " notes
//                         become items, wrapped lines join their bullet. Never touches the network.
//    • Release.media    — an optional image line in a release (`![alt](url)`, standard Markdown so
//                         GitHub's release notes show it): kept on the release, never drawn as
//                         text. The app never loads the URL — WhatsNewClip maps it to a film
//                         bundled in the app (a tiny table, version → film), else shows nothing.
//    • AppVersion       — numeric version compare ("1.6.10" > "1.6.9").
//
//  WhatsNew.swift decides what to show at launch; ChangelogViews.swift draws the sheet and
//  Settings › Updates › Release Notes.

import Foundation
import SwiftUI

// MARK: - Model

struct Changelog: Equatable {
    struct Item: Equatable, Identifiable {
        enum Kind: Equatable { case bullet, paragraph, note }
        let id: Int
        var kind: Kind
        /// Inline Markdown (bold, italics, `code`, links), wrapped lines joined with a space.
        var text: String
        var children: [Item] = []
    }

    struct Section: Equatable, Identifiable {
        let id: Int
        /// "New", "Changed", "Fixed"… — nil for items straight under the release heading.
        var heading: String?
        var items: [Item] = []

        /// An SF Symbol for the heading (Classic's sheet and Settings). Unknown headings get a
        /// plain list glyph.
        var symbol: String {
            let h = (heading ?? "").lowercased()
            if h.contains("new") { return "sparkles" }
            if h.contains("fix") { return "wrench.and.screwdriver" }
            if h.contains("improv") || h.contains("better") { return "wand.and.stars" }
            if h.contains("chang") { return "arrow.triangle.2.circlepath" }
            if h.contains("fast") || h.contains("perf") { return "hare" }
            if h.contains("battery") || h.contains("power") { return "battery.100" }
            if h.contains("retire") || h.contains("remov") { return "archivebox" }
            if h.contains("secur") { return "lock.shield" }
            return "list.bullet"
        }

        /// The symbol's colour in Classic (one hue per kind of change).
        var tint: Color {
            switch symbol {
            case "sparkles": return .orange
            case "wrench.and.screwdriver": return .green
            case "wand.and.stars": return .purple
            case "arrow.triangle.2.circlepath": return .blue
            case "hare": return .pink
            case "battery.100": return .green
            case "archivebox": return .brown
            default: return .secondary
            }
        }
    }

    struct Release: Equatable, Identifiable {
        var id: String { label }
        /// The version as compared ("1.6.8").
        let version: String
        /// The version as printed: "1.6.8", or "1.1.2 and earlier".
        let label: String
        /// The release's name ("Frame rate, your way"); may be empty.
        let title: String
        /// A date from the heading ("2026-11-24"), if it has one.
        let date: String?
        var sections: [Section] = []
        /// The release's image line, if it has one (the first; later ones are dropped).
        var media: Media?

        var isEmpty: Bool { sections.allSatisfy { $0.items.isEmpty } }
    }

    /// A release's picture: `![Retro, assembled](https://…/media/whatsnew/1.7.0.webp)`.
    struct Media: Equatable {
        /// The alt text (the clip's accessibility label in the app).
        var alt: String
        /// As written; the app only reads its name (WhatsNewClip), never fetches it.
        var url: String
    }

    /// Newest first, as in the file.
    var releases: [Release]

    func release(for version: String) -> Release? {
        releases.first { AppVersion.compare($0.version, version) == .orderedSame }
    }

    /// The newest release older than `version` that has notes.
    func release(before version: String) -> Release? {
        releases.first { AppVersion.compare($0.version, version) == .orderedAscending && !$0.isEmpty }
    }
}

// MARK: - Parser

extension Changelog {
    /// The bundled CHANGELOG.md, parsed once. Empty if the resource is missing.
    static let bundled: Changelog = {
        guard let url = Bundle.main.url(forResource: "CHANGELOG", withExtension: "md"),
              let text = try? String(contentsOf: url, encoding: .utf8) else { return Changelog(releases: []) }
        return parse(text)
    }()

    static func parse(_ markdown: String) -> Changelog {
        var releases: [Release] = []
        var current: Release?
        var nextID = 0
        func newID() -> Int { nextID += 1; return nextID }

        /// Where the next continuation line goes: the last item and its depth.
        var lastPath: [Int] = []          // indices into section.items / children
        var lastKind: Item.Kind?
        var blankSinceItem = false

        func finishRelease() {
            if var r = current {
                r.sections.removeAll { $0.items.isEmpty }
                if !r.isEmpty || !r.title.isEmpty { releases.append(r) }
            }
            current = nil
            lastPath = []; lastKind = nil
        }

        func ensureSection() {
            guard current != nil else { return }
            if current!.sections.isEmpty { current!.sections.append(Section(id: newID(), heading: nil)) }
        }

        /// Appends to the item at `path` in the last section.
        func appendText(_ s: String, at path: [Int]) {
            guard current != nil, !current!.sections.isEmpty, !path.isEmpty else { return }
            let si = current!.sections.count - 1
            func walk(_ items: inout [Item], _ p: ArraySlice<Int>) {
                guard let i = p.first, items.indices.contains(i) else { return }
                if p.count == 1 {
                    items[i].text += (items[i].text.isEmpty ? "" : " ") + s
                } else {
                    walk(&items[i].children, p.dropFirst())
                }
            }
            walk(&current!.sections[si].items, path[...])
        }

        /// Adds an item at `depth` (0 = top level; deeper only under an existing bullet).
        func addItem(_ item: Item, depth: Int) {
            guard current != nil else { return }
            ensureSection()
            let si = current!.sections.count - 1
            var d = min(depth, lastPath.count)        // can't skip a level
            if d > 0, lastKind == nil { d = 0 }
            func insert(_ items: inout [Item], _ p: ArraySlice<Int>, _ level: Int) -> [Int] {
                if level == 0 {
                    items.append(item)
                    return [items.count - 1]
                }
                guard let i = p.first, items.indices.contains(i) else {
                    items.append(item); return [items.count - 1]
                }
                return [i] + insert(&items[i].children, p.dropFirst(), level - 1)
            }
            lastPath = insert(&current!.sections[si].items, lastPath[...], d)
            lastKind = item.kind
        }

        for raw in markdown.components(separatedBy: .newlines) {
            let line = raw.replacingOccurrences(of: "\t", with: "    ")
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let indent = line.prefix { $0 == " " }.count

            if trimmed.isEmpty { blankSinceItem = true; continue }

            // Headings
            if let level = headingLevel(trimmed) {
                let text = trimmed.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if level <= 1 { continue }                       // "# Changelog"
                if level == 2 {
                    finishRelease()
                    current = releaseHeading(text)                // nil → skipped block
                    blankSinceItem = false
                    continue
                }
                // ### and deeper: a section of the current release
                guard current != nil else { continue }
                current!.sections.append(Section(id: newID(), heading: stripInline(text)))
                lastPath = []; lastKind = nil; blankSinceItem = false
                continue
            }
            guard current != nil else { continue }
            if trimmed.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" }) && trimmed.count >= 3 { continue }   // rule

            // An image line: the release's media (checked before the wrapped-line rule, so it
            // never joins the bullet above it)
            if let media = imageLine(trimmed) {
                if current!.media == nil { current!.media = media }
                blankSinceItem = true
                continue
            }

            // Bullets: "- ", "* ", "+ ", "1. "
            if let body = bulletBody(trimmed) {
                addItem(Item(id: newID(), kind: .bullet, text: body), depth: indent / 2)
                blankSinceItem = false
                continue
            }
            // A blockquote note ("> **Installing:** …"), joined across its lines
            if trimmed.hasPrefix(">") {
                let body = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                if lastKind == .note, !blankSinceItem, lastPath.count == 1 {
                    appendText(body, at: lastPath)
                } else {
                    addItem(Item(id: newID(), kind: .note, text: body), depth: 0)
                }
                blankSinceItem = false
                continue
            }
            // A wrapped line: joins the item above (indented, or straight after it)
            if let kind = lastKind, kind != .note, !lastPath.isEmpty, indent > 0 || !blankSinceItem {
                appendText(trimmed, at: lastPath)
                blankSinceItem = false
                continue
            }
            // Prose
            addItem(Item(id: newID(), kind: .paragraph, text: trimmed), depth: 0)
            blankSinceItem = false
        }
        finishRelease()
        return Changelog(releases: releases)
    }

    private static func headingLevel(_ s: String) -> Int? {
        let hashes = s.prefix { $0 == "#" }.count
        guard hashes > 0, hashes <= 6 else { return nil }
        let rest = s.dropFirst(hashes)
        return rest.isEmpty || rest.first == " " ? hashes : nil
    }

    /// `![alt](url)` or `![alt](url "title")`, alone on a line.
    static func imageLine(_ s: String) -> Media? {
        guard s.hasPrefix("!["),
              let m = imagePattern.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              let alt = Range(m.range(at: 1), in: s), let url = Range(m.range(at: 2), in: s) else { return nil }
        return Media(alt: stripInline(String(s[alt])), url: String(s[url]))
    }
    private static let imagePattern = try! NSRegularExpression(
        pattern: #"^!\[([^\]]*)\]\(\s*<?([^\s<>()]+)>?(?:\s+"[^"]*")?\s*\)$"#)

    private static func bulletBody(_ s: String) -> String? {
        for marker in ["- ", "* ", "+ "] where s.hasPrefix(marker) {
            return String(s.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
        }
        if let r = s.range(of: #"^\d{1,3}[.)] "#, options: .regularExpression) {
            return String(s[r.upperBound...]).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    /// "1.6.8 — Frame rate, your way", "[1.6.8] - 2026-11-24", "v1.7.0: Title (2026-12-01)",
    /// "1.1.2 and earlier". Nil when there's no version (e.g. "Unreleased").
    static func releaseHeading(_ heading: String) -> Release? {
        var text = heading.trimmingCharacters(in: .whitespaces)
        guard let r = text.range(of: #"^\[?v?(\d+(?:\.\d+){0,3})\]?"#, options: .regularExpression) else { return nil }
        let version = text[r].trimmingCharacters(in: CharacterSet(charactersIn: "[]vV"))
        text = String(text[r.upperBound...])

        // A date anywhere after the version
        var date: String?
        if let d = text.range(of: #"\(?\b\d{4}-\d{2}-\d{2}\b\)?"#, options: .regularExpression) {
            date = text[d].trimmingCharacters(in: CharacterSet(charactersIn: "()"))
            text.removeSubrange(d)
        }
        let separators = CharacterSet(charactersIn: "—–-:·|").union(.whitespaces)
        let lead = text.trimmingCharacters(in: .whitespaces).unicodeScalars.first
        let startsWithSeparator = lead.map { CharacterSet(charactersIn: "—–-:·|").contains($0) } ?? false
        let rest = text.trimmingCharacters(in: separators)
        if !rest.isEmpty, !startsWithSeparator {
            // "1.1.2 and earlier": the words belong to the version
            return Release(version: version, label: "\(version) \(rest)", title: "", date: date)
        }
        return Release(version: version, label: version, title: stripInline(rest), date: date)
    }

    /// A heading's text without Markdown emphasis marks.
    static func stripInline(_ s: String) -> String {
        s.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespaces)
    }
}

// MARK: - Clips

/// A release's clip in the app. The media line names a picture on the web for GitHub
/// (`…/whatsnew/<version>.webp`); the app never fetches it but plays a film it bundles: the
/// name after `whatsnew/` (the version) looked up here. No media line, another kind of name or
/// no row → no clip.
enum WhatsNewClip {
    /// `whatsnew/<version>` → a bundled film's base name; the app plays `<base>-light` or
    /// `<base>-dark` (.mov, with a .jpg poster) for the appearance it wears. A release with its
    /// own clip bundles the film and adds a row.
    static let films: [String: String] = [
        "1.9.1": "whatsnew-1.9.1-notch", // DotStudio's tab in NotchTune (drawn by NotchTune's WhatsNewFilmTests)
        "1.9.0": "whatsnew-1.9.0-lyrics", // one screen, one knob (tools/whatsnew-lyrics)
        "1.8.0": "whatsnew-1.9.0-lyrics", // the same film: only the drawing of the styles differs
        "1.7.0": "whatsnew-1.7.0-retro", // Retro, assembled (App/ThemeFilms; the Theme picker keeps its own films)
    ]

    /// Films that look the same in light and dark (the notch is always black): one file, no suffix.
    private static let alike: Set<String> = ["whatsnew-1.9.1-notch"]

    /// The bundled film's base name for a media line, or nil.
    static func film(for media: Changelog.Media?) -> String? {
        guard let media, let url = URL(string: media.url) else { return nil }
        let parts = url.path.split(separator: "/")
        guard parts.count >= 2, parts[parts.count - 2] == "whatsnew", let last = parts.last else { return nil }
        return films[(String(last) as NSString).deletingPathExtension]
    }

    /// The film for a release in light or dark: "whatsnew-1.7.0-retro-dark".
    static func filmName(for release: Changelog.Release, dark: Bool) -> String? {
        film(for: release.media).map { alike.contains($0) ? $0 : "\($0)-\(dark ? "dark" : "light")" }
    }
}

// MARK: - Versions

enum AppVersion {
    /// The running app's version (CFBundleShortVersionString), or DOTSTUDIO_WHATSNEW_VERSION.
    static var running: String {
        if let v = override { return v }
        return Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0"
    }
    /// Renders pin this (UIShots); the env hook sets it for a dev run.
    static var override: String? = ProcessInfo.processInfo.environment["DOTSTUDIO_WHATSNEW_VERSION"]

    static func components(_ v: String) -> [Int] {
        let core = v.trimmingCharacters(in: CharacterSet(charactersIn: "vV ")).split(separator: "-").first ?? ""
        return core.split(separator: ".").map { Int($0.prefix { $0.isNumber }) ?? 0 }
    }

    static func compare(_ a: String, _ b: String) -> ComparisonResult {
        let x = components(a), y = components(b)
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    static func isValid(_ v: String) -> Bool { v.range(of: #"^v?\d+(\.\d+)*"#, options: .regularExpression) != nil }
}
