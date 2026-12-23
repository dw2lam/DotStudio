//  UnixSocket.swift — the Unix-domain sockets DotStudio keeps in its store: their address, and
//  opening one to listen on. The AI bridge (AIBridge.swift) and the remote (App/Remote) each have
//  their own.

import Foundation

enum UnixSocket {
    /// nil: the path is too long for a socket's address (104 bytes, its ending included).
    static func address(_ path: String) -> sockaddr_un? {
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for (i, b) in bytes.enumerated() { raw[i] = b }
            raw[bytes.count] = 0
        }
        return addr
    }

    /// Writing after the other side has gone fails (EPIPE) instead of ending the process.
    static func ignoreSignals(_ fd: Int32) {
        var one: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    /// Listens at `path`, mode 0600, in place of whatever socket file is there. nil: it couldn't,
    /// and there's no file (no file = nobody listens).
    static func listen(at path: String, backlog: Int32 = 8) -> Int32? {
        guard var addr = address(path) else { return nil }
        unlink(path)
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return nil }
        let old = umask(0o077)
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        umask(old)
        guard rc == 0, Darwin.listen(s, backlog) == 0 else { close(s); unlink(path); return nil }
        chmod(path, 0o600)
        return s
    }

    /// 0, or why it couldn't (errno). ECONNREFUSED: a socket file left by an app that quit or crashed.
    static func connect(_ fd: Int32, to path: String) -> Int32 {
        guard var addr = address(path) else { return ENAMETOOLONG }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        return rc == 0 ? 0 : errno
    }
}
