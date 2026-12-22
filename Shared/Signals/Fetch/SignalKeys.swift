//  SignalKeys.swift — which signal, at which address, a saved API key may be sent to.
//
//  A key belongs to the address it was saved for (scheme, host and port), which is kept with it.
//  Assistants can edit signals, so an address can change under a key: it then stays unused until
//  the user enters it again in Settings. Only Settings moves a key to another address, when the
//  user changes the address there. The app's keys are in the Keychain (App/Signals/SignalKeychain);
//  tools/mcp-selftest runs these same rules on a fake store.

import Foundation

/// What reading a key found.
enum SignalKeyLookup: Equatable {
    case found(String)
    case missing
    /// The item is there but this build may not read it without asking (an update re-signed
    /// the app), or it was saved for another address: the user re-enters the key in Settings.
    case needsReentry
    case failed(OSStatus)
}

/// Where the keys are. `address` nil = no key saved for this signal; "" = a key without an address
/// (typed in Settings a moment ago, or saved by a version before 1.9.1).
protocol SignalKeyStore {
    func read(_ id: UUID, interactive: Bool) -> SignalKeyLookup
    func address(_ id: UUID) -> String?
    func save(_ key: String, for id: UUID, address: String)
    func remove(_ id: UUID)
}

enum SignalKeys {
    /// The key to send with `s`, only if it was saved for where `s` goes. `current`: the same
    /// signal as it's saved now, when `s` is the user's unsaved edit of it (Settings' Test).
    static func key(for s: Signal, current: Signal? = nil, in store: SignalKeyStore, interactive: Bool = false) -> SignalKeyLookup {
        guard var saved = store.address(s.id) else { return .missing }
        // An older version's key that couldn't be read at launch without asking (`adopt`): the
        // user's Test may ask, if it was the user who chose the address.
        if saved.isEmpty, interactive, let c = current, !c.createdByAI, let a = address(c) {
            guard move(s.id, to: a, in: store, interactive: true) else { return store.read(s.id, interactive: false) }
            saved = a
        }
        guard !saved.isEmpty, saved == address(s) || (current != nil && saved == address(current!)) else { return .needsReentry }
        return store.read(s.id, interactive: interactive)
    }

    /// At launch, before anything is fetched: keys from older versions get the address their
    /// signal has now. One whose signal sends no key any more goes.
    static func adopt(_ signals: [Signal], in store: SignalKeyStore) {
        for s in signals where store.address(s.id)?.isEmpty == true {
            if let a = address(s) { move(s.id, to: a, in: store) } else { store.remove(s.id) }
        }
    }

    /// The user just saved `s` in Settings (`before`: as it was until now). A key typed there is
    /// for this address; one that was good for the address before comes along.
    static func savedInSettings(_ s: Signal, before: Signal?, in store: SignalKeyStore) {
        guard let now = address(s), let saved = store.address(s.id), saved != now else { return }
        if saved.isEmpty || saved == before.flatMap(address) { move(s.id, to: now, in: store) }
    }

    @discardableResult
    private static func move(_ id: UUID, to address: String, in store: SignalKeyStore, interactive: Bool = false) -> Bool {
        guard case .found(let key) = store.read(id, interactive: interactive) else { return false }
        store.save(key, for: id, address: address)
        return true
    }

    /// Where a signal's key goes ("https://api.waqi.info:443"); nil = it sends none.
    static func address(_ s: Signal) -> String? {
        s.kind == .web && s.auth != nil ? address(ofURL: s.url) : nil
    }

    /// The address a signal's URL is at; nil = none, or one that itself moves with {lat} / {lon}.
    static func address(ofURL template: String?) -> String? {
        guard let t = template, let a = origin(SignalPolicy.resolvedURL(t, location: nil)),
              a == origin(SignalPolicy.resolvedURL(t, location: (89.9, 179.9))) else { return nil }
        return a
    }

    /// Scheme, host and port of a URL.
    static func origin(_ url: URL?) -> String? {
        guard let url, let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        return "\(scheme)://\(host):\(url.port ?? (scheme == "http" ? 80 : 443))"
    }
}
