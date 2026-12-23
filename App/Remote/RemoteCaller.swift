//  RemoteCaller.swift — only NotchTune may connect to the remote: the app at the other end of a
//  connection is checked by its code signature before it's answered.

import Foundation
import Security

enum RemoteCaller {
    /// NotchTune's bundle ids: the one it's released with, and the one it may move to.
    static let notchTuneIDs = ["app.notchtune.dev", "app.notchtune"]

    /// What an installed NotchTune is signed as.
    static let notchTune = "(identifier \"app.notchtune.dev\" or identifier \"app.notchtune\")"
        + " and certificate leaf = H\"2cb82ebdfea9e586eaecad0b514e155390fa1147\""

    /// Whether the process that opened this connection is NotchTune. It's known by its audit token,
    /// which belongs to that one process (a pid can be used again).
    static func isNotchTune(_ fd: Int32) -> Bool { isSigned(fd, as: notchTune) }

    static func isSigned(_ fd: Int32, as text: String) -> Bool {
        guard let token = auditToken(fd), let requirement = requirement(text) else { return false }
        var code: SecCode?
        let attributes = [kSecGuestAttributeAudit: token] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return false }
        return SecCodeCheckValidity(code, [], requirement) == errSecSuccess
    }

    static func requirement(_ text: String) -> SecRequirement? {
        var requirement: SecRequirement?
        return SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess ? requirement : nil
    }

    private static func auditToken(_ fd: Int32) -> Data? {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
              size == socklen_t(MemoryLayout<audit_token_t>.size) else { return nil }
        return withUnsafeBytes(of: &token) { Data($0) }
    }

    /// The process at the other end, to tell NotchTune quitting from NotchTune letting go.
    static func pid(_ fd: Int32) -> pid_t {
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        return getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 ? pid : 0
    }
}
