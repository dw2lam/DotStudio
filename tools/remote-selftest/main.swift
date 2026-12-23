//  tools/remote-selftest/main.swift — see run.sh. The checks run on a thread of their own as the other
//  app would (a plain blocking socket), against the real server and hub on the main queue.

import Foundation
import Security

setvbuf(stdout, nil, _IOLBF, 0)
var failures = 0
var passes = 0
func check(_ ok: Bool, _ what: String) {
    print((ok ? "  ok   " : "  FAIL ") + what)
    if ok { passes += 1 } else { failures += 1 }
}

func argument(_ name: String) -> String? {
    let all = CommandLine.arguments
    return all.firstIndex(of: name).flatMap { $0 + 1 < all.count ? all[$0 + 1] : nil }
}

// MARK: The other app

final class Peer {
    let fd: Int32
    private var buffer = Data()

    init?(_ path: String) {
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        UnixSocket.ignoreSignals(fd)
        guard UnixSocket.connect(fd, to: path) == 0 else { Darwin.close(fd); return nil }
    }

    func send(_ text: String) { send(Data((text + "\n").utf8)) }
    @discardableResult
    func send(_ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { return false }
                off += n
            }
            return true
        }
    }

    enum Got { case line(Data), closed, nothing }

    /// The next line, within `seconds`.
    func next(_ seconds: Double = 2) -> Got {
        let end = Date().addingTimeInterval(seconds)
        while true {
            if let i = buffer.firstIndex(of: 10) {
                let line = buffer[buffer.startIndex..<i]
                buffer = Data(buffer[(i + 1)...])
                return .line(Data(line))
            }
            let left = end.timeIntervalSinceNow
            guard left > 0 else { return .nothing }
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&p, 1, Int32(left * 1000) + 1) > 0 else { return .nothing }
            var bytes = [UInt8](repeating: 0, count: 65536)
            let n = read(fd, &bytes, bytes.count)
            guard n > 0 else { return .closed }
            buffer.append(contentsOf: bytes[0..<n])
        }
    }

    func object(_ seconds: Double = 2) -> [String: Any]? {
        guard case .line(let l) = next(seconds) else { return nil }
        return (try? JSONSerialization.jsonObject(with: l)) as? [String: Any]
    }
    func event(_ seconds: Double = 2) -> String? { object(seconds)?["event"] as? String }
    func isClosed(_ seconds: Double = 2) -> Bool { if case .closed = next(seconds) { return true } else { return false } }
    func isQuiet(_ seconds: Double) -> Bool { if case .nothing = next(seconds) { return true } else { return false } }
    func close() { Darwin.close(fd) }

    /// Says hello and takes the welcome and the first state.
    func greet(holdsMenu: Bool = false) -> Bool {
        send(#"{"op":"hello","protocol":1,"client":"NotchTune","version":"3.0.0","holdsMenu":\#(holdsMenu)}"#)
        return event() == "welcome" && event() == "state"
    }
}

let store = URL(fileURLWithPath: ProcessInfo.processInfo.environment["DOTSTUDIO_STORE_DIR"]!)
let path = RemoteWire.socketURL(store).path

// A second copy of this program: an app that connects, holds the menu, and is killed.
if argument("--hold") != nil {
    guard let p = Peer(path), p.greet(holdsMenu: true) else { exit(1) }
    print("holding")
    while true { sleep(60) }
}

// MARK: The app's side

var current = RemoteState()
var reads = 0
var requests: [(RemoteOp, RemoteRequest)] = []
var refreshes = 0
var clientChanges = 0

func makeHub(limits: RemoteServer.Limits = .init(), allows: @escaping (Int32) -> Bool = { _ in true }) -> RemoteHub {
    let hub = RemoteHub(store: store, appVersion: "9.9.9", limits: limits, allows: allows)
    hub.state = { reads += 1; return current }
    hub.refresh = { refreshes += 1 }
    hub.onRequest = { op, request, client in
        requests.append((op, request))
        if op == .stills {
            for s in request.styles ?? [] { hub.send(RemoteStill(style: s, stamp: "a", jpeg: nil), to: client.id) }
        } else if op == .setWallpaper {
            hub.fail(op, "That style isn't there any more.", to: client.id)
        }
    }
    hub.onClients = { _ in clientChanges += 1 }
    return hub
}

func onMain<T>(_ body: () -> T) -> T { DispatchQueue.main.sync(execute: body) }
/// Waits for something on the app's side.
func eventually(_ seconds: Double = 2, _ test: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if onMain(test) { return true }; usleep(10_000) }
    return onMain(test)
}
func bigState() -> RemoteState {
    var s = RemoteState()
    s.styles = (0..<4000).map { RemoteState.Style(id: UUID(), name: "Style number \($0)", kind: "scene", stamp: "0123456789abcdef") }
    return s
}

// MARK: Checks

func wire() {
    print("the words")
    func read(_ s: String) -> RemoteRequest? { RemoteRequest.read(Data(s.utf8)) }
    check(read(#"{"op":"holdMenu","on":true,"later":[1,{"a":2}]}"#)?.on == true, "a key it doesn't know is ignored")
    let future = read(#"{"op":"dance","style":3}"#)
    check(future != nil && future?.known == nil, "an op it doesn't know is read, and known as nothing")
    check(read(#"{"op":"playScreensaver","style":7}"#)?.styleID == nil, "a key of the wrong type is as good as missing")
    check(read(#"{"op":"lyrics","size":1,"onDesktop":null}"#).map { $0.size == 1 && $0.onDesktop == nil } == true, "a whole number is a size; null is missing")
    check(read("nonsense") == nil && read("[1]") == nil && read(#"{"client":"x"}"#) == nil, "garbage, a list and an object with no op aren't requests")

    let text = String(decoding: RemoteWire.line(current)!, as: UTF8.self)
    check(text.hasSuffix("}\n") && text.dropLast().firstIndex(of: "\n") == nil, "an event is one line")
    check(!text.contains("null") && !text.contains("\"night\"") && !text.contains("\"displays\""), "what isn't there is left out, not null")
    check(text.contains(#""event":"state""#), "the state says it's one")
    check(RemoteWire.line(RemoteStill(style: "x", stamp: "", jpeg: nil)).map { !String(decoding: $0, as: UTF8.self).contains("jpeg") } == true,
          "a still that couldn't be drawn has no jpeg")
    check(argument("--info-plist").flatMap(Int.init) == RemoteWire.version, "project.yml's DotStudioRemote is RemoteWire.version")
}

/// The document's own example is a state this app could send, key for key.
func document() {
    print("docs/remote.md")
    guard let file = argument("--docs"), let text = try? String(contentsOfFile: file, encoding: .utf8),
          let start = text.range(of: "```json\n"), let end = text.range(of: "```", range: start.upperBound..<text.endIndex) else {
        check(false, "it has an example state"); return
    }
    let id = UUID().uuidString
    let example = text[start.upperBound..<end.lowerBound].replacingOccurrences(of: "\"UUID\"", with: "\"\(id)\"")
    let data = Data(example.utf8)
    guard let state = try? JSONDecoder().decode(RemoteState.self, from: data), let line = RemoteWire.line(state),
          let ours = try? JSONSerialization.jsonObject(with: line) as? NSDictionary,
          let theirs = try? JSONSerialization.jsonObject(with: data) as? NSDictionary else {
        check(false, "its example is a state"); return
    }
    check(ours == theirs, "its example is a state, with nothing lost or added on the way through")
    for op in ["hello", "holdMenu", "refresh", "stills", "playScreensaver", "setWallpaper", "followScreensaver", "pauseWallpaper",
               "stopWallpaper", "lyrics", "lyricsDisplay", "answer", "open", "update", "quit"] {
        if RemoteOp(rawValue: op) == nil || !text.contains("| `\(op)` |") { check(false, "\(op) is in the document and in the app") }
    }
}

func talking() {
    print("one app")
    // A socket file left by an app that crashed.
    let stale = UnixSocket.listen(at: path)!
    close(stale)
    check(Peer(path) == nil && FileManager.default.fileExists(atPath: path), "a stale socket file: nobody answers")
    let hub = makeHub()
    check(onMain { hub.start() }, "the server starts in its place")
    let mode = (try? FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int) ?? 0
    check(mode == 0o600, "the socket file is the user's alone (0600)")
    onMain { reads = 0; hub.changed(); hub.changed() }
    usleep(250_000)
    check(onMain { reads } == 0, "nobody connected: a change isn't even looked at")

    let early = Peer(path)!
    early.send(#"{"op":"quit"}"#)
    check(early.isClosed() && onMain { requests.isEmpty }, "anything before hello closes the connection, and does nothing")

    let app = Peer(path)!
    app.send(#"{"op":"hello","protocol":1,"client":"NotchTune","version":"3.0.0","holdsMenu":true}"#)
    let welcome = app.object()
    check(welcome?["event"] as? String == "welcome" && welcome?["protocol"] as? Int == 1 && welcome?["version"] as? String == "9.9.9", "welcome, with the version")
    check(app.event() == "state", "then the state")
    check(onMain { hub.holdsMenu && hub.clients.first?.name == "NotchTune" && hub.clients.first?.pid == getpid() }, "it's known, with its process, and holds the menu")
    check(onMain { refreshes } == 1, "the setup was looked at again before the state")

    onMain { hub.changed() }
    check(app.isQuiet(0.3), "nothing changed: nothing is sent")
    onMain {
        for i in 1...20 { current.wallpaper.status = "Status \(i)"; hub.changed() }
    }
    let changed = app.object()
    check((changed?["wallpaper"] as? [String: Any])?["status"] as? String == "Status 20" && app.isQuiet(0.3), "twenty changes at once are one state, the last")
    let start = Date()
    var got = 0
    while Date().timeIntervalSince(start) < 1 {
        onMain { current.wallpaper.status = "\(Date())\(got)"; hub.changed() }
        if case .line = app.next(0.02) { got += 1 }
    }
    check((5...11).contains(got), "changes without a pause: no more than ten a second (\(got))")
    while case .line = app.next(0.3) {}

    app.send(#"{"op":"playScreensaver","style":"\#(UUID().uuidString)"}"# + "\n" + #"{"op":"refresh"}"#)
    check(eventually { requests.map(\.0) == [.playScreensaver, .refresh] }, "two ops in one write arrive, in order")
    app.send(Data(#"{"op":"hold"#.utf8)); usleep(50_000); app.send(#"Menu","on":false}"#)
    check(eventually { !hub.holdsMenu }, "an op in two pieces arrives; the menu is let go")
    app.send("what?\n\n{}\n[]\n" + #"{"op":"tomorrow"}"# + "\n" + #"{"op":"holdMenu","on":true}"#)
    check(eventually { hub.holdsMenu } && onMain { requests.count } == 2, "garbage, blank lines and ops from tomorrow are passed over")
    let style = UUID().uuidString
    app.send(#"{"op":"stills","styles":["\#(style)"]}"#)
    let still = app.object()
    check(still?["event"] as? String == "still" && still?["style"] as? String == style, "a still comes back")
    app.send(#"{"op":"setWallpaper","style":"\#(style)"}"#)
    let failed = app.object()
    check(failed?["event"] as? String == "failed" && failed?["op"] as? String == "setWallpaper" && (failed?["message"] as? String)?.isEmpty == false, "and so does what failed")
    app.send(#"{"op":"hello","client":"NotchTune","version":"3.0.1","holdsMenu":false}"#)
    check(app.event() == "welcome" && app.event() == "state" && onMain { !hub.holdsMenu && hub.clients.count == 1 }, "hello again: answered again, still one app")

    print("two apps")
    let other = Peer(path)!
    check(other.greet(holdsMenu: true) && onMain { hub.clients.count == 2 && hub.holdsMenu }, "both are connected")
    onMain { current.setup = "notChosen"; hub.changed() }
    check(app.object()?["setup"] as? String == "notChosen" && other.object()?["setup"] as? String == "notChosen", "both hear of a change")
    other.close()
    check(eventually { !hub.holdsMenu && hub.clients.count == 1 }, "the one that held the menu closes: it's let go")

    print("lines too long")
    app.send(Data(repeating: 0x61, count: RemoteWire.maxLine + 10))
    check(app.isClosed() && eventually { hub.clients.isEmpty }, "a line over 1 MB closes the connection")

    onMain { hub.stop() }
    check(!FileManager.default.fileExists(atPath: path), "stopping takes the socket file away")
}

func badReaders() {
    print("apps that don't behave")
    var limits = RemoteServer.Limits()
    limits.hello = 0.4
    limits.stall = 0.5
    limits.waiting = 3 << 20
    limits.clients = 2
    let hub = makeHub(limits: limits)
    onMain { current = bigState(); _ = hub.start() }

    let silent = Peer(path)!
    let from = Date()
    check(silent.isClosed(3) && Date().timeIntervalSince(from) < 2, "one that never says hello is let go")

    // Never reads: the state (bigger than a socket's buffer) waits, nothing moves.
    let deaf = Peer(path)!
    deaf.send(#"{"op":"hello","holdsMenu":true}"#)
    check(eventually { hub.holdsMenu }, "one that never reads connects")
    let slowest = onMain { () -> Double in
        var worst = 0.0
        for _ in 0..<20 {
            let t = Date()
            current.setup = current.setup == "ready" ? "notChosen" : "ready"
            hub.changed()
            worst = max(worst, Date().timeIntervalSince(t))
        }
        return worst
    }
    check(slowest < 0.02, "the app's main thread never waits for it")
    check(eventually(4) { hub.clients.isEmpty && !hub.holdsMenu }, "it's let go once nothing has moved for a while, and the menu with it")

    // Asks for more than it reads: dropped by how much waits, before the time is up.
    let greedy = Peer(path)!
    greedy.send(#"{"op":"hello"}"#)
    _ = eventually { hub.clients.count == 1 }
    let big = RemoteStill(style: "x", stamp: "", jpeg: String(repeating: "A", count: 900_000))
    let id = onMain { hub.clients.first?.id ?? 0 }
    onMain { for _ in 0..<6 { hub.send(big, to: id) } }
    check(eventually(0.4) { hub.clients.isEmpty }, "one that lets too much pile up is let go at once")

    // Slow, but reading: kept.
    let slow = Peer(path)!
    slow.send(#"{"op":"hello"}"#)
    var bytes = [UInt8](repeating: 0, count: 8192), total = 0
    let until = Date().addingTimeInterval(1.6)
    while Date() < until { let n = read(slow.fd, &bytes, bytes.count); if n <= 0 { break }; total += n; usleep(60_000) }
    check(onMain { hub.clients.count == 1 } && total > 100_000, "a slow one that keeps reading stays")

    let second = Peer(path)!
    check(second.greet(), "a second one fits")
    let third = Peer(path)
    check(third == nil || third!.isClosed(), "more than the most there may be are turned away")
    onMain { hub.stop(); current = RemoteState() }
}

func dying() {
    print("an app that's killed")
    let hub = makeHub()
    onMain { _ = hub.start() }
    let p = Process()
    p.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
    p.arguments = ["--hold", "yes"]
    let out = Pipe()
    p.standardOutput = out
    try! p.run()
    _ = out.fileHandleForReading.availableData
    check(eventually { hub.holdsMenu && hub.clients.first?.pid == p.processIdentifier }, "another process holds the menu")
    kill(p.processIdentifier, SIGKILL)
    check(eventually { !hub.holdsMenu && hub.clients.isEmpty }, "killed: the menu is let go")
    p.waitUntilExit()

    // A second DotStudio took the path over: this one leaves its file alone.
    let taken = UnixSocket.listen(at: path)!
    onMain { hub.stop() }
    check(FileManager.default.fileExists(atPath: path), "stopping leaves a socket file that isn't its own")
    close(taken)
    unlink(path)
}

func callers() {
    print("who may connect")
    let hub = makeHub(allows: RemoteCaller.isNotchTune)
    onMain { clientChanges = 0; _ = hub.start() }
    let stranger = Peer(path)!
    stranger.send(#"{"op":"hello","protocol":1,"client":"NotchTune","version":"3.0.0","holdsMenu":true}"#)
    check(stranger.isClosed(5) && onMain { hub.clients.isEmpty && clientChanges == 0 }, "this program says it's NotchTune, isn't, and is hung up on")
    onMain { hub.stop() }

    var answers: [Bool] = []
    let me = makeHub(allows: { fd in
        answers = [RemoteCaller.isSigned(fd, as: "identifier \"dotstudio.remote-selftest\""), RemoteCaller.isSigned(fd, as: "identifier \"dotstudio.other\"")]
        return true
    })
    onMain { _ = me.start() }
    let p = Peer(path)!
    check(p.greet() && answers == [true, false], "a caller is told apart by its signature")
    onMain { me.stop() }

    guard let requirement = RemoteCaller.requirement(RemoteCaller.notchTune) else { check(false, "NotchTune's signature is spelled right"); return }
    check(true, "NotchTune's signature is spelled right")
    let installed = URL(fileURLWithPath: "/Applications/NotchTune.app")
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(installed as CFURL, [], &code) == errSecSuccess, let code else {
        print("  --   NotchTune isn't installed here: not compared with it"); return
    }
    check(SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSDoNotValidateResources), requirement) == errSecSuccess, "the NotchTune installed here matches it")
}

func menuBarItem() {
    print("the menu bar item")
    typealias P = MenuHoldPolicy
    check(P().showsItem && P().staysOpen, "menu-bar mode: there, and DotStudio stays open without a window")
    check(!P(menuBarMode: false).showsItem && !P(menuBarMode: false).staysOpen, "menu-bar mode off: neither")
    check(P(menuBarMode: false, plays: true).showsItem && P(menuBarMode: false, plays: true).staysOpen, "…but for a wallpaper or lyrics: both")
    for (mode, plays) in [(true, false), (true, true), (false, true), (false, false)] {
        let held = P(menuBarMode: mode, plays: plays, held: true)
        check(!held.showsItem && held.staysOpen, "NotchTune has the controls: away, and it stays open (menu-bar mode \(mode), playing \(plays))")
        var left = held
        left.held = false
        check(left.showsItem == (mode || plays) && left.staysOpen == (mode || plays), "…and when it leaves, the usual rule")
    }
    check(P(held: true, hides: false).showsItem, "the setting off: both")
    check(!P(menuBarMode: false, held: true, hides: false).showsItem && P(menuBarMode: false, held: true, hides: false).staysOpen,
          "…with menu-bar mode off there's no item to hide, and NotchTune is still the way in")
    check(!P(expected: true).showsItem && P(menuBarMode: false, expected: true).staysOpen == false, "about to connect: not shown yet; only a connection keeps it open")
    check(P(held: true, canOpenWindows: false).showsItem, "not away while only its label could open a window")
    check(P(held: true, lent: true).showsItem && P(menuBarMode: false, held: true, lent: true).showsItem, "out for a moment to open one")
    check(P(menuBarMode: false, background: true).showsItem && P(menuBarMode: false, background: true).staysOpen, "started in the background: there until NotchTune takes over")

    func wait(_ last: Bool, _ hides: Bool, _ running: Bool, _ installed: Bool, _ login: Bool) -> Double? {
        P.wait(heldLast: last, hides: hides, running: running, installed: installed, login: login)
    }
    check(wait(false, true, true, true, true) == nil && wait(true, false, true, true, true) == nil, "never connected, or the setting off: the item shows at once")
    check(wait(true, true, true, true, false) == P.connects, "it runs: a few seconds for it to connect")
    check(wait(true, true, false, true, true) == P.opens, "at login, not running yet: a little longer")
    check(wait(true, true, false, true, false) == nil && wait(true, true, false, false, true) == nil, "not running on any other launch, or gone from this Mac: at once")
}

Thread.detachNewThread {
    wire()
    menuBarItem()
    document()
    talking()
    badReaders()
    dying()
    callers()
    print(failures == 0 ? "remote: PASS (\(passes) checks)" : "remote: FAIL (\(failures) of \(passes + failures))")
    exit(failures == 0 ? 0 : 1)
}
dispatchMain()
