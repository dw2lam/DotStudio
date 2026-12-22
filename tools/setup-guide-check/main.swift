//  setup-guide-check — checks App/SetupGuideStore.swift and how App/Installer.swift updates the
//  installed saver (see run.sh). Writes only to a temporary folder of its own.

import AppKit

var failures = 0
func check(_ ok: Bool, _ what: String) {
    print("\(ok ? "ok  " : "FAIL") \(what)")
    if !ok { failures += 1 }
}

// MARK: Synthetic stores

func config(_ module: String) -> Data {
    try! PropertyListSerialization.data(fromPropertyList: ["module": ["relative": module]], format: .binary, options: 0)
}
func entry(_ module: String?, type: String = "individual") -> [String: Any] {
    guard let module else { return ["Type": type] }
    let provider = module == "default" ? "default" : "com.apple.wallpaper.choice.screen-saver"
    var choice: [String: Any] = ["Provider": provider]
    if module != "default" { choice["Configuration"] = config(module) }
    return ["Type": type, "Idle": ["Content": ["Choices": [choice], "Shuffle": "$null"]]]
}
func store(_ root: [String: Any]) -> Data {
    try! PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
}

let ours = "file:///Users/me/Library/Screen%20Savers/DotStudio.saver"
let drift = "file:///System/Library/ExtensionKit/Extensions/Drift.appex"
let A = "AAAAAAAA-0000-0000-0000-000000000001", B = "BBBBBBBB-0000-0000-0000-000000000002"
typealias D = WallpaperStoreReader.Display

// Two displays on Space "": A chose DotStudio, B chose Drift; stale Spaces mention DotStudio.
let twoDisplays = store([
    "AllSpacesAndDisplays": "$null",
    "SystemDefault": entry(drift),
    "Spaces": [
        "": ["Default": entry(drift), "Displays": [A: entry(ours), B: entry(drift)]],
        "OLD-SPACE": ["Default": entry(ours), "Displays": [B: entry(ours)]],
    ],
    "Displays": [A: entry(ours), B: entry(ours)],
])
let r1 = WallpaperStoreReader.resolve(indexData: twoDisplays,
                                      displays: [D(uuid: A, isMain: true, currentSpace: ""),
                                                 D(uuid: B, isMain: false, currentSpace: "")])
check(r1 == .init(perDisplay: [true, false]), "per display, current Space only: 1 of 2 (\(String(describing: r1)))")

// Linked display falls through to the Space's Default; "default" provider is macOS's own
// screensaver, whatever SystemDefault names (a display's new Space: seen 2026-12-15).
let linked = store([
    "AllSpacesAndDisplays": "$null",
    "SystemDefault": entry(ours),
    "Spaces": ["S1": ["Default": entry("default"), "Displays": [A: entry(nil, type: "linked")]]],
])
let r2 = WallpaperStoreReader.resolve(indexData: linked, displays: [D(uuid: A, isMain: true, currentSpace: "S1")])
check(r2?.perDisplay == [false], "linked → Space default → provider default → macOS's own, not DotStudio")

// A real "linked" entry (shape copied from macOS's store, IDs anonymized): no Idle; one
// `Linked` choice that is the wallpaper AND the screensaver (an Aerial shown as the saver).
func linkedEntry(provider: String = "com.apple.wallpaper.choice.aerials") -> [String: Any] {
    var choice: [String: Any] = ["Provider": provider, "Files": [Any]()]
    if provider != "default" {
        choice["Configuration"] = try! PropertyListSerialization.data(
            fromPropertyList: ["assetID": "00000000-AAAA-0000-0000-000000000000"], format: .binary, options: 0)
    }
    return ["Type": "linked", "Linked": ["Content": ["Choices": [choice], "Shuffle": "$null"]]]
}

// Linked Aerial on the display, DotStudio everywhere above it: the Aerial runs, not DotStudio.
let linkedAerial = store([
    "AllSpacesAndDisplays": "$null",
    "SystemDefault": entry(ours),
    "Spaces": ["S1": ["Default": entry(ours), "Displays": [A: linkedEntry()]]],
    "Displays": [A: entry(ours)],
])
let r5 = WallpaperStoreReader.resolve(indexData: linkedAerial, displays: [D(uuid: A, isMain: true, currentSpace: "S1")])
check(r5?.perDisplay == [false], "linked display entry (Aerial as saver) → not DotStudio, no fall-through")

// Linked Aerial as the Space's Default: the display without its own entry shows the Aerial.
let linkedDefault = store([
    "AllSpacesAndDisplays": "$null",
    "SystemDefault": entry(ours),
    "Spaces": ["S1": ["Default": linkedEntry(), "Displays": [String: Any]()]],
    "Displays": [A: entry(ours)],
])
check(WallpaperStoreReader.resolve(indexData: linkedDefault, displays: [D(uuid: A, isMain: true, currentSpace: "S1")])?.perDisplay
      == [false], "linked Space Default (Aerial) → not DotStudio")

// Linked AllSpacesAndDisplays (Aerial everywhere) beats a DotStudio display choice.
let linkedEverywhere = store([
    "AllSpacesAndDisplays": linkedEntry(),
    "SystemDefault": entry(ours),
    "Spaces": ["S1": ["Displays": [A: entry(ours)]]],
])
check(WallpaperStoreReader.resolve(indexData: linkedEverywhere, displays: [D(uuid: A, isMain: true, currentSpace: "S1")])?.perDisplay
      == [false], "linked AllSpacesAndDisplays (Aerial) → not DotStudio on every display")

// Linked with provider "default" → macOS's own.
let linkedToDefault = store([
    "AllSpacesAndDisplays": "$null",
    "SystemDefault": entry(ours),
    "Spaces": ["S1": ["Default": entry(drift), "Displays": [A: linkedEntry(provider: "default")]]],
])
check(WallpaperStoreReader.resolve(indexData: linkedToDefault, displays: [D(uuid: A, isMain: true, currentSpace: "S1")])?.perDisplay
      == [false], "linked → provider default → macOS's own, not DotStudio")

// Linked with no choice at all (malformed / emptied) still falls through: → Space Default (DotStudio).
let linkedEmpty = store([
    "AllSpacesAndDisplays": "$null",
    "SystemDefault": entry(drift),
    "Spaces": ["S1": ["Default": entry(ours), "Displays": [A: ["Type": "linked", "Linked": ["Content": ["Choices": [Any]()]]]]]],
])
check(WallpaperStoreReader.resolve(indexData: linkedEmpty, displays: [D(uuid: A, isMain: true, currentSpace: "S1")])?.perDisplay
      == [true], "linked without a choice → falls through to Space Default (DotStudio)")
check(WallpaperStoreReader.mentionsSaver(indexData: linkedAerial) == true
      && WallpaperStoreReader.mentionsSaver(indexData: store(["AllSpacesAndDisplays": linkedEntry(), "SystemDefault": entry(drift)])) == false,
      "fallback scan reads Linked choices too")

// AllSpacesAndDisplays wins over everything.
let everywhere = store([
    "AllSpacesAndDisplays": entry(drift),
    "SystemDefault": entry(ours),
    "Spaces": ["": ["Displays": [A: entry(ours)]]],
])
let r3 = WallpaperStoreReader.resolve(indexData: everywhere, displays: [D(uuid: A, isMain: true, currentSpace: "")])
check(r3?.perDisplay == [false], "AllSpacesAndDisplays applies to every display")

// Unknown Space → the display's own entry → SystemDefault.
let r4 = WallpaperStoreReader.resolve(indexData: twoDisplays, displays: [D(uuid: B, isMain: false, currentSpace: nil)])
check(r4?.perDisplay == [true], "no current Space: the display's own entry")
check(WallpaperStoreReader.resolve(indexData: Data("nope".utf8), displays: []) == nil, "garbage → nil")
check(WallpaperStoreReader.mentionsSaver(indexData: twoDisplays) == true, "fallback scan finds DotStudio")

let spacesConf: [String: Any] = ["Management Data": ["Monitors": [
    ["Display Identifier": "Main", "Current Space": ["uuid": ""]],
    ["Display Identifier": B, "Current Space": ["uuid": "S2"]],
    ["Display Identifier": "STALE"],
]]]
let cs = WallpaperStoreReader.currentSpaces(spacesConfiguration: spacesConf)
check(cs == ["Main": "", B: "S2"], "current Spaces from com.apple.spaces")
check(WallpaperStoreReader.space(for: A, in: cs) == "" && WallpaperStoreReader.space(for: B, in: cs) == "S2",
      "a display without its own Spaces uses Main's")

// MARK: pmset

let pmset = """
Battery Power:
 Sleep On Power Button 1
 displaysleep         2
 sleep                1
AC Power:
 displaysleep         10
 sleep                0
"""
let t = DisplaySleepTimers.parse(pmsetCustom: pmset)
check(t == DisplaySleepTimers(battery: 2, ac: 10, ups: nil), "pmset -g custom: battery 2, AC 10")
check(DisplaySleepTimers.parse(pmsetCustom: "AC Power:\n displaysleep 0\n").hasBattery == false, "desktop Mac: no battery section")
check(SetupWords.duration(seconds: 300) == "5 minutes" && SetupWords.duration(seconds: 3600) == "1 hour"
      && SetupWords.short(seconds: 120) == "2 min", "durations in words")

// MARK: This Mac (a read-only copy of the real store)

if CommandLine.arguments.count > 1 {
    let url = URL(fileURLWithPath: CommandLine.arguments[1])
    let data = try! Data(contentsOf: url)
    var ids = [CGDirectDisplayID](repeating: 0, count: 16)
    var n: UInt32 = 0
    CGGetActiveDisplayList(16, &ids, &n)
    let spaces = WallpaperStoreReader.currentSpaces(
        spacesConfiguration: CFPreferencesCopyAppValue("SpacesDisplayConfiguration" as CFString, "com.apple.spaces" as CFString))
    let displays: [D] = ids.prefix(Int(n)).compactMap { id in
        guard CGDisplayMirrorsDisplay(id) == kCGNullDirectDisplay,
              let u = CGDisplayCreateUUIDFromDisplayID(id)?.takeRetainedValue(),
              let s = CFUUIDCreateString(nil, u) as String? else { return nil }
        return D(uuid: s, isMain: CGDisplayIsMain(id) != 0, currentSpace: WallpaperStoreReader.space(for: s, in: spaces))
    }
    let r = WallpaperStoreReader.resolve(indexData: data, displays: displays)
    print("this Mac: \(displays.count) display(s) \(displays.map { "\($0.uuid.prefix(8)) space=\($0.currentSpace.map { "'\($0.prefix(8))'" } ?? "?")" })")
    print("this Mac: DotStudio chosen on \(r?.chosen ?? -1) of \(r?.total ?? -1); any mention: \(WallpaperStoreReader.mentionsSaver(indexData: data).map(String.init) ?? "?")")
    check(r != nil && r!.total == max(displays.count, 1), "the real store parses (\(data.count) bytes)")
    // Every entry (linked ones included) carries a readable screensaver choice.
    if let root = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any] {
        var entries: [Any] = [root["SystemDefault"] as Any]
        if let a = root["AllSpacesAndDisplays"] as? [String: Any] { entries.append(a) }
        entries += (root["Displays"] as? [String: Any] ?? [:]).values
        for case let s as [String: Any] in (root["Spaces"] as? [String: Any] ?? [:]).values {
            if let d = s["Default"] { entries.append(d) }
            entries += (s["Displays"] as? [String: Any] ?? [:]).values
        }
        let isLinked = { (e: Any) in ((e as? [String: Any])?["Type"] as? String) == "linked" }
        let linkedCount = entries.filter(isLinked).count
        let unread = entries.filter { WallpaperStoreReader.idleModule($0) == nil }.count
        print("this Mac: \(entries.count) store entries, \(linkedCount) linked, \(unread) without a readable choice")
        check(unread == 0, "every real entry (incl. \(linkedCount) linked) resolves to a choice")
    }

    let p = Process()
    p.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
    p.arguments = ["-g", "custom"]
    let pipe = Pipe(); p.standardOutput = pipe
    try? p.run(); p.waitUntilExit()
    let timers = DisplaySleepTimers.parse(pmsetCustom: String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
    print("this Mac: display sleep battery=\(timers.battery.map(String.init) ?? "-") ac=\(timers.ac.map(String.init) ?? "-") min")
    check(timers.ac != nil || timers.battery != nil, "pmset parses on this Mac")
}

// MARK: Where the app runs from (Move to Applications)

let home = "/Users/me"
check(!AppLocation.shouldOfferMove(bundlePath: "/Applications/DotStudio.app", home: home), "location: /Applications → stay")
check(!AppLocation.shouldOfferMove(bundlePath: "/Applications/Utilities/DotStudio.app", home: home), "location: a subfolder of /Applications → stay")
check(!AppLocation.shouldOfferMove(bundlePath: "/Users/me/Applications/DotStudio.app", home: home), "location: ~/Applications → stay")
check(AppLocation.shouldOfferMove(bundlePath: "/private/var/folders/x/T/AppTranslocation/1234-ABCD/d/DotStudio.app", home: home),
      "location: App Translocation → offer the move")
check(AppLocation.shouldOfferMove(bundlePath: "/Users/me/Downloads/DotStudio.app", home: home), "location: Downloads → offer the move")
check(AppLocation.shouldOfferMove(bundlePath: "/Volumes/DotStudio 1.4.5/DotStudio.app", home: home), "location: the disk image → offer the move")
check(!AppLocation.shouldOfferMove(bundlePath: "/Users/me/Developer/DotStudio/build/Build/Products/Release/DotStudio.app", home: home),
      "location: a build product → never")
check(AppLocation.shouldOfferMove(bundlePath: "/ApplicationsOld/DotStudio.app", home: home), "location: a look-alike folder → offer the move")
check(AppLocation.shouldOfferMove(bundlePath: "/Users/me/Applications Backup/DotStudio.app", home: home),
      "location: ~/Applications Backup → offer the move")

// MARK: Updating the installed saver (temporary folders only)

do {
    let fm = FileManager.default
    let base = fm.temporaryDirectory.appendingPathComponent("saver-update-\(UUID().uuidString)")
    let folder = base.appendingPathComponent("Screen Savers")
    let installed = folder.appendingPathComponent("DotStudio.saver")
    /// A small saver bundle with this build number; `film` is its last file.
    func saver(_ build: String, at url: URL) throws {
        try fm.createDirectory(at: url.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
        try fm.createDirectory(at: url.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleVersion": build, "CFBundleExecutable": "DotStudio"], format: .xml, options: 0)
            .write(to: url.appendingPathComponent("Contents/Info.plist"))
        try Data(build.utf8).write(to: url.appendingPathComponent("Contents/MacOS/DotStudio"))
        try Data(build.utf8).write(to: url.appendingPathComponent("Contents/Resources/film"))
    }
    /// The build number every file of the installed saver has; nil when they differ or one is missing.
    func whole() -> String? {
        let film = try? String(contentsOf: installed.appendingPathComponent("Contents/Resources/film"), encoding: .utf8)
        let code = try? String(contentsOf: installed.appendingPathComponent("Contents/MacOS/DotStudio"), encoding: .utf8)
        let info = NSDictionary(contentsOf: installed.appendingPathComponent("Contents/Info.plist"))?["CFBundleVersion"] as? String
        return film == code && code == info ? info : nil
    }
    func alone() -> Bool { (try? fm.contentsOfDirectory(atPath: folder.path)) == ["DotStudio.saver"] }

    let old = base.appendingPathComponent("old.saver"), new = base.appendingPathComponent("new.saver")
    try saver("9", at: old); try saver("10", at: new)
    try Installer.replace(installed, with: old)
    check(whole() == "9" && alone(), "saver: a first install, nothing left beside it")
    check(Installer.isOutdated(installed, bundled: new) && !Installer.isOutdated(installed, bundled: old), "saver: 9 is older than 10, not than itself")

    // A copy that fails part-way: one file can't be read
    let film = new.appendingPathComponent("Contents/Resources/film").path
    chmod(film, 0)
    var failed = false
    do { try Installer.replace(installed, with: new) } catch { failed = true }
    check(failed && whole() == "9" && alone(), "saver: the copy fails → the old one stays whole, nothing left beside it")
    check(Installer.isOutdated(installed, bundled: new), "saver: …and the next launch tries again")
    chmod(film, 0o644)

    // A bundle without its code is never swapped in
    let broken = base.appendingPathComponent("broken.saver")
    try saver("11", at: broken)
    try fm.removeItem(at: broken.appendingPathComponent("Contents/MacOS/DotStudio"))
    failed = false
    do { try Installer.replace(installed, with: broken) } catch { failed = true }
    check(failed && whole() == "9" && alone(), "saver: an incomplete new one is refused, the old one stays")

    // Leftovers of a copy that was cut short, a downloaded app's quarantine mark, attributes of the old one
    try saver("8", at: folder.appendingPathComponent(".DotStudio.saver.new"))
    let mark = "0081;00000000;Safari;"
    setxattr(new.path, "com.apple.quarantine", mark, mark.utf8.count, 0, 0)
    setxattr(installed.path, "com.example.old", "x", 1, 0, 0)
    try Installer.replace(installed, with: new)
    check(whole() == "10" && alone(), "saver: updated to 10 over a leftover copy")
    check(getxattr(installed.path, "com.apple.quarantine", nil, 0, 0, 0) < 0 && getxattr(installed.path, "com.example.old", nil, 0, 0, 0) < 0,
          "saver: no quarantine mark, nothing kept from the old one")

    // Half a saver (an update that broke off): replaced, whatever its version
    try fm.removeItem(at: installed.appendingPathComponent("Contents/Info.plist"))
    check(Installer.isOutdated(installed, bundled: new), "saver: half a bundle counts as outdated")
    try Installer.replace(installed, with: new)
    check(whole() == "10", "saver: …and is made whole again")

    // A developer's link gives way to a copy; what it pointed at stays
    try fm.removeItem(at: installed)
    try fm.createSymbolicLink(at: installed, withDestinationURL: old)
    try Installer.replace(installed, with: new)
    check(whole() == "10" && (try? fm.destinationOfSymbolicLink(atPath: installed.path)) == nil
          && fm.fileExists(atPath: old.appendingPathComponent("Contents/Info.plist").path), "saver: a link is replaced by a copy")
    try? fm.removeItem(at: base)
} catch {
    check(false, "saver update: \(error)")
}

print(failures == 0 ? "all checks passed" : "\(failures) check(s) FAILED")
exit(failures == 0 ? 0 : 1)
