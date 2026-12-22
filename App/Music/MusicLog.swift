//  MusicLog.swift — the music monitor's debug log.

import Foundation

/// Appends "[music] …" lines to the debug log (one write(2) per line, O_APPEND, so lines
/// from several threads never interleave). Off unless DOTSTUDIO_MUSIC_MONITOR_LOG=1 or
/// debug.enabled exists.
struct MusicLog: Sendable {
    let enabled: Bool
    let url: URL?
    let stderr: Bool

    private static let stamp: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    func write(_ message: String) {
        guard enabled else { return }
        let line = "[music \(Self.stamp.string(from: Date()))] \(message)\n"
        if stderr { FileHandle.standardError.write(Data(line.utf8)) }
        guard let url else { return }
        let fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard fd >= 0 else { return }
        _ = line.withCString { Darwin.write(fd, $0, strlen($0)) }
        close(fd)
    }
}
