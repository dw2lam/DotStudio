//  SharedStore.swift — where presets + media live, shared between app and saver.
//
//  The library lives in ~/Library/Application Support/DotStudio. The app (not
//  sandboxed) owns and writes it. The screensaver runs inside Apple's sandboxed
//  `legacyScreenSaver` host, whose entitlements allow read-only access to the
//  whole filesystem (`temporary-exception.files.absolute-path.read-only: /`), so
//  it reads the same folder by its real path.
//
//  Before 1.3 the app wrote into the host's own container instead. macOS's
//  "access data from other apps" protection blocks that (EPERM) unless the user
//  approves — and an ad-hoc-signed app is a "new app" after every update, so the
//  approval never stuck. The old container is now only a read fallback for the
//  saver and a one-time migration source for the app.

import Foundation
import QuartzCore

enum StoreRole { case app, saver }

final class SharedStore {
    static let folderName = "DotStudio"
    static let legacyHost = "com.apple.ScreenSaver.Engine.legacyScreenSaver"

    /// The user's real home — inside the sandbox `homeDirectoryForCurrentUser`
    /// points at the container, so ask the password database.
    static var realHome: URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    /// ~/Library/Application Support/DotStudio — the shared library folder.
    static var sharedDir: URL {
        realHome.appendingPathComponent("Library/Application Support/\(folderName)", isDirectory: true)
    }

    /// The folder the app's store uses: `sharedDir`, or DOTSTUDIO_STORE_DIR (dev/test).
    static var appBaseDir: URL {
        if let dir = ProcessInfo.processInfo.environment["DOTSTUDIO_STORE_DIR"] {
            return URL(fileURLWithPath: dir, isDirectory: true)
        }
        return sharedDir
    }

    /// Pre-1.3 location, inside the screensaver host's container.
    static var legacyContainerDir: URL {
        realHome.appendingPathComponent(
            "Library/Containers/\(legacyHost)/Data/Library/Application Support/\(folderName)", isDirectory: true)
    }

    let baseDir: URL
    let mediaDir: URL
    let libraryURL: URL
    /// Somewhere this process may write (debug log, corrupt-library backups). The
    /// saver can only read `baseDir`, so it logs into its own container.
    let writableDir: URL
    /// Debug logging is opt-in: `touch debug.enabled` next to library.json.
    /// Checked once at init so shipping saver launches don't touch a log file.
    let debugEnabled: Bool
    /// Why the most recent save failed (shown in the app's alert).
    private(set) var lastSaveError: String?
    /// library.json is there, but the last read got nothing out of it and no copy could be made:
    /// it's the only one, so `save` leaves it alone.
    private var libraryUnread = false
    /// library.json as the last read found it (nil inside: no file); nil = never read here.
    private var readStamp: FileStamp??

    init(role: StoreRole) {
        let fm = FileManager.default
        switch role {
        case .app where ProcessInfo.processInfo.environment["DOTSTUDIO_STORE_DIR"] != nil:
            // Dev/test override: keep headless renders away from the real library.
            baseDir = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DOTSTUDIO_STORE_DIR"]!, isDirectory: true)
            writableDir = baseDir
        case .app:
            baseDir = SharedStore.sharedDir
            writableDir = baseDir
            SharedStore.migrateFromContainer(to: baseDir)
        case .saver:
            let own = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appendingPathComponent(SharedStore.folderName, isDirectory: true)
            let shared = SharedStore.sharedDir
            // Prefer the shared folder; fall back to the container for a pre-1.3 app.
            baseDir = fm.fileExists(atPath: shared.appendingPathComponent("library.json").path) ? shared : own
            writableDir = own
            try? fm.createDirectory(at: own, withIntermediateDirectories: true)
        }
        mediaDir = baseDir.appendingPathComponent("media", isDirectory: true)
        libraryURL = baseDir.appendingPathComponent("library.json")
        if role == .app { try? fm.createDirectory(at: mediaDir, withIntermediateDirectories: true) }
        debugEnabled = fm.fileExists(atPath: baseDir.appendingPathComponent("debug.enabled").path)
            || fm.fileExists(atPath: writableDir.appendingPathComponent("debug.enabled").path)
    }

    /// One-time move of a pre-1.3 library out of the screensaver's container.
    /// Best effort: macOS may refuse to let us read it, and then we start fresh.
    private static func migrateFromContainer(to dir: URL) {
        let fm = FileManager.default
        let newLib = dir.appendingPathComponent("library.json")
        guard !hasLibrary(in: dir) else { return }
        let old = legacyContainerDir
        guard let data = try? Data(contentsOf: old.appendingPathComponent("library.json")) else { return }
        try? fm.createDirectory(at: dir.appendingPathComponent("media"), withIntermediateDirectories: true)
        if let media = try? fm.contentsOfDirectory(at: old.appendingPathComponent("media"),
                                                   includingPropertiesForKeys: nil) {
            for f in media {
                try? fm.copyItem(at: f, to: dir.appendingPathComponent("media").appendingPathComponent(f.lastPathComponent))
            }
        }
        try? data.write(to: newLib, options: .atomic)
    }

    // MARK: Library

    /// Outcome of reading library.json. `.missing`: there is no file (a first launch), the only
    /// case that may start a new library. `.corrupt`: the file is there but couldn't be read or
    /// decoded — the caller must NOT overwrite it blindly. A timestamped backup has already been
    /// made; nil = it couldn't be, and `save` refuses.
    enum LibraryLoad {
        case loaded(Library)
        case missing
        case corrupt(backup: URL?)
    }

    func loadLibrary() -> LibraryLoad {
        readStamp = .some(FileStamp(path: libraryURL.path))
        libraryUnread = false
        let data: Data
        do { data = try Data(contentsOf: libraryURL) } catch {
            // Only "there is no file" starts a new library.
            guard SharedStore.hasLibrary(in: baseDir) else { return .missing }
            debug("library.json couldn't be read (\(error))")
            libraryUnread = true
            return .corrupt(backup: nil)
        }
        do {
            var lib = try JSONDecoder().decode(Library.self, from: data)
            // Params from any build, or a hand-edited file: clamped to their ranges (in-range
            // values untouched), so no renderer converts or loops on 1e300 / NaN (SafeNumbers).
            lib.sanitize()
            return .loaded(lib)
        } catch {
            let backup = backupCorruptLibrary()
            libraryUnread = backup == nil
            debug("library.json corrupt (\(error)) — backup: \(backup?.lastPathComponent ?? "FAILED")")
            return .corrupt(backup: backup)
        }
    }

    /// library.json is in `dir`, whether or not it can be opened. A link to somewhere that isn't
    /// there right now (a drive that isn't connected) counts too — for the file or its folder.
    private static func hasLibrary(in dir: URL) -> Bool {
        var s = stat()
        if lstat(dir.appendingPathComponent("library.json").path, &s) == 0 || errno != ENOENT { return true }
        return lstat(dir.path, &s) == 0 && stat(dir.path, &s) != 0
    }

    /// Convenience for callers that treat missing and corrupt the same (e.g. Shots).
    func load() -> Library? {
        if case .loaded(let lib) = loadLibrary() { return lib }
        return nil
    }

    /// Preserve an undecodable library.json before anything can overwrite it.
    /// Named after the corrupt file's mtime so the saver's 1 Hz reload poll reuses
    /// one backup per corruption instead of minting a new file every second. A file of that name
    /// that isn't a whole copy (cut short by a full disk) doesn't count: the next name is used.
    private func backupCorruptLibrary() -> URL? {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = fmt.string(from: libraryModified() ?? Date())
        let fm = FileManager.default
        for n in 1...9 {
            let dst = writableDir.appendingPathComponent("library.json.backup-\(stamp)" + (n == 1 ? "" : "-\(n)"))
            if fm.contentsEqual(atPath: dst.path, andPath: libraryURL.path) { return dst }   // already saved
            if fm.fileExists(atPath: dst.path) { continue }
            return (try? fm.copyItem(at: libraryURL, to: dst)) == nil ? nil : dst
        }
        return nil
    }

    /// `overwriting`: the app, whose library in memory is the one that counts while it runs. Anyone
    /// else (dotstudio-mcp, editing the file while the app is closed) is refused when the file
    /// changed since this store read it: the app opened meanwhile, and what it wrote stands.
    @discardableResult
    func save(_ library: Library, overwriting: Bool = false) -> Bool {
        if libraryUnread {
            lastSaveError = "The library that's there couldn't be read, so it was left as it is."
            return false
        }
        if !overwriting, let read = readStamp, read != FileStamp(path: libraryURL.path) {
            lastSaveError = "The library was changed in DotStudio meanwhile. Nothing was written; try again."
            return false
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try enc.encode(library)
            try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
            try data.write(to: libraryURL, options: .atomic)
            if readStamp != nil { readStamp = .some(FileStamp(path: libraryURL.path)) }
            lastSaveError = nil
            return true
        } catch {
            lastSaveError = (error as NSError).localizedDescription
                + " [\((error as NSError).domain) \((error as NSError).code)]"
            debug("library.json save FAILED: \(error)")
            return false
        }
    }

    func libraryModified() -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: libraryURL.path)[.modificationDate]) as? Date
    }

    // MARK: Debug

    /// Callers on several threads (the live wallpaper's render thread) append whole lines.
    private static let debugLock = NSLock()

    func debug(_ message: String) {
        guard debugEnabled else { return }
        SharedStore.debugLock.lock(); defer { SharedStore.debugLock.unlock() }
        let url = writableDir.appendingPathComponent("debug.log")
        let line = message + "\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(Data(line.utf8)); try? h.close()
        } else {
            try? line.data(using: .utf8)?.write(to: url)
        }
    }

    /// A debug line tagged and time-stamped, `[tag 1234.567] message`; nothing is built while
    /// debug logging is off.
    func debug(_ tag: String, _ message: @autoclosure () -> String) {
        guard debugEnabled else { return }
        debug("[\(tag) \(String(format: "%.3f", CACurrentMediaTime()))] \(message())")
    }

    // MARK: Media

    /// Where a stored file is: always directly inside media/. The names come out of files (the
    /// library, a shared style), so one that isn't a plain file name leads to nothing.
    func mediaURL(_ filename: String) -> URL {
        mediaDir.appendingPathComponent(DisplayImage.isSafeName(filename) ? filename : "unavailable")
    }

    /// Copy an imported file into the shared media folder, returning the stored filename.
    @discardableResult
    func importMedia(from src: URL) throws -> String {
        let ext = src.pathExtension
        let name = UUID().uuidString + (ext.isEmpty ? "" : "." + ext)
        let dst = mediaURL(name)
        if FileManager.default.fileExists(atPath: dst.path) {
            try FileManager.default.removeItem(at: dst)
        }
        try FileManager.default.copyItem(at: src, to: dst)
        return name
    }
}
