//  SignalPolicy.swift — which signals may be fetched, and from where (docs/signals-design.md §2;
//  the rules in words: SignalFetch.swift).
//
//  Test hook (DEBUG builds only — compiled out of Release): DOTSTUDIO_SIGNAL_ALLOW_LOCAL=1 also
//  allows http:// and https:// to 127.0.0.1 / localhost, so tools/mcp-selftest can serve a local
//  fixture. Every other refusal (http elsewhere, private and link-local addresses, key-like query
//  parameters) still holds with it on. DOTSTUDIO_SIGNAL_FAKE_DNS (DEBUG only too) replaces the
//  lookups AI-made fetches make with a fixed table, so the self-test checks the DNS refusals
//  without a real lookup.

import Foundation

enum SignalPolicy {
    static let maxBytes = 256 * 1024
    static let maxFileBytes = 64 * 1024
    static let timeout: TimeInterval = 10
    static let maxRedirects = 3
    static let filesDirName = "signal-files"
    static let keyLikeParams: Set<String> = ["key", "apikey", "api_key", "api-key", "token", "access_token",
                                             "appid", "secret", "password", "sig", "signature"]

    static func filesDir(_ store: URL) -> URL { store.appendingPathComponent(filesDirName, isDirectory: true) }

    /// The self-test's local fixture hook (see the header). Never honoured in Release.
    static var allowLocal: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.environment["DOTSTUDIO_SIGNAL_ALLOW_LOCAL"] == "1"
        #else
        return false
        #endif
    }

    /// The URL to fetch, with `{lat}` / `{lon}` filled (nil location: placeholders → "0.0").
    static func resolvedURL(_ template: String, location: (lat: Double, lon: Double)?) -> URL? {
        let lat = location.map { String(format: "%.1f", ($0.lat * 10).rounded() / 10) } ?? "0.0"
        let lon = location.map { String(format: "%.1f", ($0.lon * 10).rounded() / 10) } ?? "0.0"
        return URL(string: template.replacingOccurrences(of: "{lat}", with: lat).replacingOccurrences(of: "{lon}", with: lon))
    }

    static func usesLocation(_ template: String) -> Bool { template.contains("{lat}") || template.contains("{lon}") }

    /// Why a URL may not be fetched (nil = fine). `forAI`: the host policy for AI-made signals.
    static func refusal(_ url: URL?, forAI: Bool) -> String? {
        guard let url, let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = c.scheme?.lowercased(), let rawHost = c.host, !rawHost.isEmpty else {
            return "That isn't a valid URL."
        }
        let host = rawHost.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        let localFixture = allowLocal && (host == "127.0.0.1" || host == "localhost")
        if scheme != "https", !(localFixture && scheme == "http") {
            return "Only https:// URLs can be signals (this one is \(scheme)://)."
        }
        if c.user != nil || c.password != nil { return "Put no user name or password in the URL — use an API key (auth) instead." }
        for item in c.queryItems ?? [] where keyLikeParams.contains(item.name.lowercased()) {
            return "The URL carries a key in its query (\(item.name)=…). Never put a key in the URL: remove it and set `auth` {in: \"query\", name: \"\(item.name)\"} — the user then pastes the key in DotStudio ▸ Settings ▸ Signals, where it goes to the Keychain."
        }
        if forAI, !localFixture, let why = privateHost(host) { return why }
        return nil
    }

    /// Hosts an AI-made signal may not reach (nil = public).
    static func privateHost(_ host: String) -> String? {
        let h = host.hasSuffix(".") ? String(host.dropLast()) : host
        var probe4 = in_addr()
        // Numbers in an unusual form ("2130706433", "0x7f.1") are IP literals in disguise.
        if inet_pton(AF_INET, h, &probe4) != 1, h.first?.isNumber == true,
           h.allSatisfy({ $0.isHexDigit || $0 == "." || $0 == "x" }) {
            return "Use a host name or a dotted address, not \(h)."
        }
        if h == "localhost" || h.hasSuffix(".localhost") || h.hasSuffix(".local") || h.hasSuffix(".internal")
            || h.hasSuffix(".lan") || h.hasSuffix(".home.arpa") || !h.contains(".") && !h.contains(":") {
            return "Signals an assistant makes can't reach this Mac or the local network (\(h)). The user can add a signal for a local service themselves in DotStudio ▸ Settings ▸ Signals, or feed a file in signal-files."
        }
        if isPrivateAddress(h) == true {
            return "Signals an assistant makes can't reach private, loopback or link-local addresses (\(h))."
        }
        return nil
    }

    /// Whether an IP address (a literal: "10.0.0.1", "fe80::1%en0") is one an AI-made signal may
    /// not reach: unspecified, loopback, private (10/8, 172.16/12, 192.168/16), CGNAT (100.64/10),
    /// link-local (169.254/16, fe80::/10), site-local (fec0::/10), ULA (fc00::/7), multicast and
    /// reserved (224/4 and up, ff00::/8) — and the IPv6 forms that carry an IPv4 address inside
    /// (::ffff:a.b.c.d, ::a.b.c.d, 64:ff9b::/96 NAT64, 2002::/16 6to4), judged by that address.
    /// nil = not an IP literal.
    static func isPrivateAddress(_ literal: String) -> Bool? {
        let s = literal.split(separator: "%", maxSplits: 1).first.map(String.init) ?? literal   // a zone index
        var v4 = in_addr()
        if inet_pton(AF_INET, s, &v4) == 1 {
            return isPrivateV4(withUnsafeBytes(of: v4.s_addr) { Array($0) })   // network order
        }
        var v6 = in6_addr()
        if inet_pton(AF_INET6, s, &v6) == 1 {
            return isPrivateV6(withUnsafeBytes(of: v6) { Array($0) })
        }
        return nil
    }

    static func isPrivateV4(_ b: [UInt8]) -> Bool {
        guard b.count == 4 else { return true }
        return b[0] == 0 || b[0] == 10 || b[0] == 127 || (b[0] == 169 && b[1] == 254)
            || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 192 && b[1] == 168)
            || (b[0] == 100 && (64...127).contains(b[1])) || b[0] >= 224
    }

    static func isPrivateV6(_ b: [UInt8]) -> Bool {
        guard b.count == 16 else { return true }
        let zeros10 = b[0..<10].allSatisfy { $0 == 0 }
        if zeros10, b[10] == 0xff, b[11] == 0xff { return isPrivateV4(Array(b[12..<16])) }     // ::ffff:a.b.c.d
        if zeros10, b[10] == 0, b[11] == 0 {
            // :: (unspecified) and ::1 (loopback); else the deprecated IPv4-compatible ::a.b.c.d
            if b[12..<15].allSatisfy({ $0 == 0 }), b[15] <= 1 { return true }
            return isPrivateV4(Array(b[12..<16]))
        }
        if b[0] == 0x00, b[1] == 0x64, b[2] == 0xff, b[3] == 0x9b, b[4..<12].allSatisfy({ $0 == 0 }) {
            return isPrivateV4(Array(b[12..<16]))                                                // 64:ff9b::/96 (NAT64)
        }
        if b[0] == 0x20, b[1] == 0x02 { return isPrivateV4(Array(b[2..<6])) }                    // 2002::/16 (6to4)
        let linkOrSiteLocal = b[0] == 0xfe && (b[1] & 0x80) == 0x80                              // fe80::/10, fec0::/10
        let ula = (b[0] & 0xfe) == 0xfc                                                          // fc00::/7
        return linkOrSiteLocal || ula || b[0] == 0xff                                            // ff00::/8 multicast
    }

    // MARK: Where a name points (AI-made signals)
    //
    // A public NAME can still point at this Mac or the LAN (a DNS record for 10.0.0.5, or one
    // that changes between two lookups: DNS rebinding), so for an AI-made signal every fetch —
    // and every redirect — first resolves the host and refuses if ANY address is one of the
    // above. URLSession then resolves the name again itself; a record that changes in between
    // (the residual time-of-check gap) is caught after the fact: the address the connection
    // actually reached (URLSessionTaskMetrics.remoteAddress) is checked too, and a private one
    // discards the response. What that can't undo is the request itself having reached the LAN
    // host — a GET without a body, cookies or credentials (only a signal's own key, for a host
    // that kept its public name long enough to pass the first check). Through an HTTP proxy the
    // proxy resolves the name, and the peer is the proxy: only the first check applies there.

    /// The addresses a host name resolves to (numeric strings), nil = it doesn't resolve.
    /// Blocking: never on the main thread. Replaceable for tests; DEBUG builds also honour
    /// DOTSTUDIO_SIGNAL_FAKE_DNS="host=addr,addr;host2=addr" — a fixed table, no real lookups.
    static var resolve: (String) -> [String]? = { host in
        if let table = fakeDNS { return table[host.lowercased()] }
        return systemResolve(host)
    }

    /// The DEBUG-only fake resolver's table (see `resolve`). Never honoured in Release.
    static var fakeDNS: [String: [String]]? {
        #if DEBUG
        guard let raw = ProcessInfo.processInfo.environment["DOTSTUDIO_SIGNAL_FAKE_DNS"] else { return nil }
        var t: [String: [String]] = [:]
        for entry in raw.split(separator: ";") {
            let kv = entry.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            guard kv.count == 2 else { continue }
            t[kv[0].lowercased()] = kv[1].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return t
        #else
        return nil
        #endif
    }

    static func systemResolve(_ host: String) -> [String]? {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var res: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, "443", &hints, &res) == 0, let first = res else { return nil }
        defer { freeaddrinfo(first) }
        var out: [String] = []
        var p: UnsafeMutablePointer<addrinfo>? = first
        while let ai = p {
            if let sa = ai.pointee.ai_addr, let s = numericAddress(sa, Int(ai.pointee.ai_addrlen)) { out.append(s) }
            p = ai.pointee.ai_next
        }
        return out
    }

    /// A sockaddr (IPv4 or IPv6) as a numeric string; nil for anything else.
    static func numericAddress(_ sa: UnsafePointer<sockaddr>, _ len: Int) -> String? {
        var buf = [CChar](repeating: 0, count: Int(INET6_ADDRSTRLEN) + 1)
        switch Int32(sa.pointee.sa_family) {
        case AF_INET where len >= MemoryLayout<sockaddr_in>.size:
            var a = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr }
            guard inet_ntop(AF_INET, &a, &buf, socklen_t(buf.count)) != nil else { return nil }
        case AF_INET6 where len >= MemoryLayout<sockaddr_in6>.size:
            var a = sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { $0.pointee.sin6_addr }
            guard inet_ntop(AF_INET6, &a, &buf, socklen_t(buf.count)) != nil else { return nil }
        default:
            return nil
        }
        return String(cString: buf)
    }

    /// The self-test's local fixture (127.0.0.1 / localhost, DEBUG hook on) — the one loopback
    /// host the AI policy lets through, and only in a DEBUG build.
    static func isLocalFixture(_ url: URL?) -> Bool {
        guard allowLocal, let h = url?.host?.lowercased() else { return false }
        return h == "127.0.0.1" || h == "localhost"
    }

    /// The host whose addresses an AI-made fetch of `url` must check first: nil for an IP
    /// literal (`refusal` judged it already) and for the self-test's local fixture.
    static func hostToResolve(_ url: URL?) -> String? {
        guard let raw = url?.host?.lowercased(), !raw.isEmpty else { return nil }
        let host = raw.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if isLocalFixture(url) { return nil }
        if isPrivateAddress(host) != nil { return nil }
        return host.hasSuffix(".") ? String(host.dropLast()) : host
    }

    /// Why an AI-made signal may not reach `host` once it's resolved (nil = every address is
    /// public). Blocking (a DNS lookup): never on the main thread.
    static func resolvedRefusal(_ host: String, resolve: (String) -> [String]? = SignalPolicy.resolve) -> String? {
        guard let addrs = resolve(host), !addrs.isEmpty else { return "Host not found" }
        for a in addrs where isPrivateAddress(a) != false {
            return "Signals an assistant makes can't reach this Mac or the local network: \(host) points to a private, loopback or link-local address (\(a))."
        }
        return nil
    }

    /// Everything wrong with a signal definition (empty = fine). `forAI`: an assistant made or
    /// changed it (the stricter host policy). Shared by Settings and the MCP tools.
    static func validate(_ s: Signal, forAI: Bool) -> [String] {
        var out: [String] = []
        let name = s.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { out.append("The signal needs a name.") }
        if name.count > 60 { out.append("Name: 60 characters at most.") }
        switch s.kind {
        case .web:
            if let u = s.url, !u.isEmpty {
                if u.count > 2048 { out.append("The URL is longer than 2048 characters.") }
                if let why = refusal(resolvedURL(u, location: nil), forAI: forAI) { out.append(why) }
            } else { out.append("A web signal needs a url (https://…).") }
            if let p = s.pollMinutes, !(p >= Signal.minPollMinutes && p <= 1440) {
                out.append("pollMinutes is \(Int(Signal.minPollMinutes))…1440 (every 5 minutes at most).")
            }
            if let a = s.auth {
                let ok = !a.name.isEmpty && a.name.count <= 60
                    && a.name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) }
                if !ok { out.append("auth.name is a header or query name: letters, digits, - _ . (60 at most).") }
                if a.placement == .header, ["host", "cookie", "content-length", "connection"].contains(a.name.lowercased()) {
                    out.append("auth.name can't be \(a.name).")
                }
            }
        case .file:
            let f = s.file ?? ""
            if f.isEmpty { out.append("A file signal needs `file`: a file name in \(filesDirName).") }
            else if f.contains("/") || f.hasPrefix(".") || f.count > 120 || f.contains("\0") {
                out.append("`file` is a plain file name inside \(filesDirName) (no folders, not hidden).")
            }
            if s.auth != nil { out.append("Only web signals have a key.") }
        }
        if let p = s.pointer, !p.isEmpty, !p.hasPrefix("/") || p.count > 256 { out.append("pointer is a JSON Pointer: \"\" or \"/a/0/b\".") }
        if let r = s.range, r.count != 2 || !r.allSatisfy(\.isFinite) || r[0] >= r[1] { out.append("range is [low, high] with low < high.") }
        for (k, v) in [("scale", s.scale), ("offset", s.offset), ("default", s.defaultValue)] {
            if let v, !v.isFinite { out.append("\(k) must be a number.") }
        }
        if let u = s.unit, u.count > 12 { out.append("unit: 12 characters at most.") }
        return out
    }
}
