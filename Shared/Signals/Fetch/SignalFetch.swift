//  SignalFetch.swift — fetching a web signal and reading a file one (docs/signals-design.md §2).
//
//  APP AND dotstudio-mcp ONLY: project.yml excludes Signals/Fetch/** from the saver, which must
//  never touch the network. The app's SignalService schedules fetches; dotstudio-mcp's test_signal
//  fetches once (offline, a signal without a key).
//
//  Rules every fetch keeps: https only, GET only, no body, an ephemeral session (no cookies, no
//  cache), UA "DotStudio/<version>", 10 s timeout, 256 KB cap, at most 3 redirects each re-checked
//  against the same policy (and the key header dropped when the address changes). Signals an AI makes
//  can't reach localhost, *.local, or loopback / private / link-local / ULA addresses — written as
//  an address, or behind a name that resolves to one (checked before each fetch and redirect, and
//  the connection's peer after it: "Where a name points" in SignalPolicy.swift). A URL whose
//  query carries a key-like parameter is refused: keys go in `auth`, whose value only the Keychain
//  holds. Errors are short words ("HTTP 503", "Timed out") — never a URL, a header or a body.

import Foundation

// MARK: - Results

/// One leaf of a fetched document, for the outline test_signal and Settings show (never the body).
struct SignalOutlineItem: Codable, Equatable {
    var pointer: String
    var value: JSONValue
}

/// A fetch (or a file read), as the UI and the AI see it.
struct SignalFetchResult: Codable, Equatable {
    var value: SignalValue?
    var status: Int?
    var ms: Int?
    var bytes: Int?
    var error: String?
    /// Seconds the server asked us to wait (Retry-After on 429 / 503).
    var retryAfter: Double?
    var outline: [SignalOutlineItem]?
    /// The signal has a key and none is stored (or it can't be read): the user must enter it.
    var needsSecret: Bool?

    var ok: Bool { error == nil && value?.hasValue == true }
}

// MARK: - Files

enum SignalFileReader {
    /// A file signal's value now. The file must resolve (symlinks too) inside <store>/signal-files/.
    static func read(_ s: Signal, store: URL, now: Date = Date()) -> SignalFetchResult {
        guard let name = s.file, !name.isEmpty, !name.contains("/") else { return SignalFetchResult(error: "No file") }
        let dir = SignalPolicy.filesDir(store)
        let url = dir.appendingPathComponent(name)
        guard let real = realpath(url.path), let realDir = realpath(dir.path), real.hasPrefix(realDir + "/") else {
            return SignalFetchResult(error: FileManager.default.fileExists(atPath: url.path) ? "Outside signal-files" : "No such file")
        }
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: real),
              (attrs[.type] as? FileAttributeType) == .typeRegular else { return SignalFetchResult(error: "Not a file") }
        let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
        guard size <= SignalPolicy.maxFileBytes else { return SignalFetchResult(bytes: size, error: "Larger than 64 KB") }
        guard let data = FileManager.default.contents(atPath: real) else { return SignalFetchResult(error: "Can't read it") }
        let parsed = SignalExtract.parse(data, preferJSON: !(s.pointer ?? "").isEmpty)
        var r = SignalFetchResult(bytes: data.count)
        if let j = parsed.json { r.outline = JSONPointer.outline(j) }
        switch SignalExtract.value(s, json: parsed.json, text: parsed.text) {
        case .value(var v):
            v.at = now.timeIntervalSince1970
            v.stale = s.staleAfter
            r.value = v
        case .problem(let why): r.error = why
        }
        return r
    }

    private static func realpath(_ path: String) -> String? {
        guard let p = Darwin.realpath(path, nil) else { return nil }
        defer { free(p) }
        return String(cString: p)
    }
}

// MARK: - The web

enum SignalFetcher {
    static var userAgent: String {
        "DotStudio/" + ((Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "dev")
    }

    /// Fetch once. `secret`: the key from the Keychain (nil = none / not needed). `forAI`: apply
    /// the AI host policy to the URL and every redirect. Completion on an arbitrary queue.
    static func fetch(_ s: Signal, secret: String?, location: (lat: Double, lon: Double)?, forAI: Bool,
                      completion: @escaping (SignalFetchResult) -> Void) {
        guard s.kind == .web, let template = s.url else { completion(SignalFetchResult(error: "No URL")); return }
        if s.auth != nil, (secret ?? "").isEmpty { completion(SignalFetchResult(error: "Needs its key", needsSecret: true)); return }
        if SignalPolicy.usesLocation(template), location == nil { completion(SignalFetchResult(error: "No location yet")); return }
        guard let base = SignalPolicy.resolvedURL(template, location: location) else { completion(SignalFetchResult(error: "Bad URL")); return }
        if let why = SignalPolicy.refusal(base, forAI: forAI) { completion(SignalFetchResult(error: why)); return }
        var url = base
        var req = URLRequest(url: url)
        if let a = s.auth, let secret {
            switch a.placement {
            case .header: req.setValue(secret, forHTTPHeaderField: a.name)
            case .query:
                var c = URLComponents(url: url, resolvingAgainstBaseURL: false)!
                c.queryItems = (c.queryItems ?? []) + [URLQueryItem(name: a.name, value: secret)]
                url = c.url ?? url
                req.url = url
            }
        }
        req.httpMethod = "GET"
        req.timeoutInterval = SignalPolicy.timeout
        req.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        req.httpShouldHandleCookies = false
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/json, text/plain;q=0.5", forHTTPHeaderField: "Accept")

        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = nil
        cfg.httpShouldSetCookies = false
        cfg.urlCache = nil
        cfg.urlCredentialStorage = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        cfg.timeoutIntervalForRequest = SignalPolicy.timeout
        cfg.timeoutIntervalForResource = SignalPolicy.timeout + 5
        cfg.httpMaximumConnectionsPerHost = 1
        let started = Date()
        let go = { [req] in
            let delegate = FetchDelegate(signal: s, forAI: forAI, authHeader: s.auth?.placement == .header ? s.auth?.name : nil,
                                         origin: SignalKeys.origin(base), started: started, completion: completion)
            let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
            delegate.queue = session.delegateQueue
            session.dataTask(with: req).resume()
            session.finishTasksAndInvalidate()
        }
        // An AI-made signal's host name: where it points, first (see "Where a name points").
        guard forAI, let host = SignalPolicy.hostToResolve(base) else { go(); return }
        DispatchQueue.global(qos: .utility).async {
            if let why = SignalPolicy.resolvedRefusal(host) {
                completion(SignalFetchResult(ms: Int(Date().timeIntervalSince(started) * 1000), error: why))
                return
            }
            go()
        }
    }

    /// Fetch and wait (dotstudio-mcp's test_signal; never on the main thread).
    static func fetchSync(_ s: Signal, secret: String?, location: (lat: Double, lon: Double)?, forAI: Bool) -> SignalFetchResult {
        let sem = DispatchSemaphore(value: 0)
        var out = SignalFetchResult(error: "Timed out")
        fetch(s, secret: secret, location: location, forAI: forAI) { r in out = r; sem.signal() }
        _ = sem.wait(timeout: .now() + SignalPolicy.timeout + 8)
        return out
    }

    private final class FetchDelegate: NSObject, URLSessionDataDelegate {
        let signal: Signal
        let forAI: Bool
        let authHeader: String?
        let origin: String?
        let started: Date
        var completion: ((SignalFetchResult) -> Void)?
        var data = Data()
        var redirects = 0
        var refused: String?
        var tooBig = false
        var status: Int?
        var retryAfter: Double?
        /// The session's (serial) delegate queue, for work that comes back from elsewhere.
        var queue: OperationQueue?
        /// AI-made: the connection's peer was checked (metrics arrived) — and refused, if so.
        var metricsSeen = false
        var peerRefused: String?
        /// The result, held until the peer is checked.
        var pending: SignalFetchResult?

        init(signal: Signal, forAI: Bool, authHeader: String?, origin: String?, started: Date,
             completion: @escaping (SignalFetchResult) -> Void) {
            self.signal = signal; self.forAI = forAI; self.authHeader = authHeader
            self.origin = origin; self.started = started; self.completion = completion
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            redirects += 1
            if redirects > SignalPolicy.maxRedirects { refused = "Too many redirects"; completionHandler(nil); return }
            if let why = SignalPolicy.refusal(request.url, forAI: forAI) { refused = "Redirected somewhere not allowed: " + why; completionHandler(nil); return }
            var next = request
            // The key never follows a redirect to another address (host, port or scheme).
            if let h = authHeader, SignalKeys.origin(request.url) != origin { next.setValue(nil, forHTTPHeaderField: h) }
            // An AI-made signal: where the new name points, too (off this queue: it's a lookup).
            guard forAI, let host = SignalPolicy.hostToResolve(request.url) else { completionHandler(next); return }
            DispatchQueue.global(qos: .utility).async { [self, queue] in
                let why = SignalPolicy.resolvedRefusal(host)
                let finish = {
                    if let why { self.refused = "Redirected somewhere not allowed: " + why; completionHandler(nil) }
                    else { completionHandler(next) }
                }
                if let queue { queue.addOperation(finish) } else { finish() }
            }
        }

        /// The address each connection actually reached (see "Where a name points"): a private
        /// one discards the response. Delivered before didCompleteWithError.
        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            metricsSeen = true
            guard forAI, peerRefused == nil else { finishIfWaiting(); return }
            for t in metrics.transactionMetrics where t.resourceFetchType == .networkLoad && !t.isProxyConnection {
                // The self-test's local fixture (DEBUG hook) is the one loopback peer allowed.
                if SignalPolicy.isLocalFixture(t.request.url) { continue }
                guard let addr = t.remoteAddress, !addr.isEmpty else { continue }
                if SignalPolicy.isPrivateAddress(addr) != false {
                    peerRefused = "Signals an assistant makes can't reach this Mac or the local network: the server's address turned out to be private, loopback or link-local (\(addr))."
                    break
                }
            }
            finishIfWaiting()
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
            if let http = response as? HTTPURLResponse {
                status = http.statusCode
                if let ra = http.value(forHTTPHeaderField: "Retry-After"), let s = Double(ra.trimmingCharacters(in: .whitespaces)) {
                    retryAfter = min(max(s, 0), 6 * 3600)
                }
            }
            if response.expectedContentLength > Int64(SignalPolicy.maxBytes) { tooBig = true; completionHandler(.cancel); return }
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive d: Data) {
            data.append(d)
            if data.count > SignalPolicy.maxBytes { tooBig = true; dataTask.cancel() }
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            guard completion != nil, pending == nil else { return }
            let r = result(error)
            // An AI-made fetch answers only once the peer's address is checked (metrics come
            // first; should they not, it answers after a moment without the body).
            if forAI, !metricsSeen {
                pending = r
                // (Holds the delegate: the session lets go of it once the task is done.)
                DispatchQueue.global().asyncAfter(deadline: .now() + 2) { [self, queue] in
                    let late = { self.finish(peerUnknown: true) }
                    if let queue { queue.addOperation(late) } else { late() }
                }
                return
            }
            deliver(r)
        }

        /// Metrics arrived after the task completed.
        func finishIfWaiting() {
            if pending != nil { finish(peerUnknown: false) }
        }

        private func finish(peerUnknown: Bool) {
            guard var r = pending else { return }
            pending = nil
            if peerUnknown, peerRefused == nil, r.error == nil {
                r = SignalFetchResult(status: r.status, ms: r.ms, error: "Couldn't check the server's address")
            }
            deliver(r)
        }

        private func deliver(_ r: SignalFetchResult) {
            guard let completion else { return }
            self.completion = nil
            if let peerRefused {
                // Nothing of what a private address sent goes anywhere.
                completion(SignalFetchResult(status: r.status, ms: r.ms, error: peerRefused))
                return
            }
            completion(r)
        }

        private func result(_ error: Error?) -> SignalFetchResult {
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            var r = SignalFetchResult(status: status, ms: ms, bytes: data.count, retryAfter: retryAfter)
            if tooBig { r.error = "Larger than 256 KB"; return r }
            if let refused { r.error = refused; return r }
            if let e = error as? URLError {
                r.error = Self.words(e)
                return r
            } else if error != nil {
                r.error = "Couldn't connect"
                return r
            }
            guard let code = status, (200..<300).contains(code) else {
                r.error = status.map { "HTTP \($0)" } ?? "No answer"
                return r
            }
            let parsed = SignalExtract.parse(data, preferJSON: !(signal.pointer ?? "").isEmpty)
            if let j = parsed.json { r.outline = JSONPointer.outline(j) }
            switch SignalExtract.value(signal, json: parsed.json, text: parsed.text) {
            case .value(var v):
                v.at = Date().timeIntervalSince1970
                v.stale = signal.staleAfter
                r.value = v
            case .problem(let why):
                r.error = why
            }
            return r
        }

        /// A URLError in a few words (its own description can carry the URL — and so a key).
        static func words(_ e: URLError) -> String {
            switch e.code {
            case .timedOut: return "Timed out"
            case .notConnectedToInternet, .networkConnectionLost: return "Offline"
            case .cannotFindHost, .dnsLookupFailed: return "Host not found"
            case .cannotConnectToHost: return "Couldn't connect"
            case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot, .clientCertificateRejected:
                return "Secure connection failed"
            case .cancelled: return "Cancelled"
            case .httpTooManyRedirects, .redirectToNonExistentLocation: return "Too many redirects"
            case .appTransportSecurityRequiresSecureConnection: return "Only https is allowed"
            default: return "Couldn't fetch (\(e.code.rawValue))"
            }
        }
    }
}
