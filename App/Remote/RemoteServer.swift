//  RemoteServer.swift — the remote's socket (`<store>/.remote.sock`, docs/remote.md): connections that
//  stay open, lines in, lines out. No AppKit: tools/remote-selftest.
//
//  Everything here runs on one queue of its own and nothing blocks: every socket is non-blocking, and
//  what one can't take yet waits in its outbox. An app that stops reading is let go once too much
//  waits, or nothing has moved for a while — so neither it nor DotStudio's memory can be held up. A
//  state still waiting is replaced by a newer one (it's whole). With nobody connected this is one
//  listening socket: no thread, no timer.

import Foundation

final class RemoteServer {
    struct Limits {
        /// Seconds to say hello.
        var hello = 5.0
        /// Seconds a client may take nothing while something waits for it.
        var stall = 10.0
        /// Bytes that may wait for one client.
        var waiting = 16 << 20
        var clients = 8
    }

    /// What just happened, on the server's queue. The Int is the connection's, never used twice.
    enum Event {
        case hello(Int, RemoteRequest, pid: pid_t)
        case request(Int, RemoteRequest)
        case closed(Int)
    }

    private let path: String
    private let limits: Limits
    /// Whether the process that opened this connection (its descriptor) may use it.
    private let allows: (Int32) -> Bool
    private let onEvent: (Event) -> Void
    private let queue = DispatchQueue(label: "com.davidlam.DotStudio.remote", qos: .userInitiated)
    private var listener: DispatchSourceRead?
    /// The socket file that's ours (another DotStudio may have taken the path over since).
    private var inode: ino_t = 0
    private var clients: [Int: Connection] = [:]
    private var lastID = 0

    init(path: String, limits: Limits = Limits(), allows: @escaping (Int32) -> Bool, onEvent: @escaping (Event) -> Void) {
        self.path = path
        self.limits = limits
        self.allows = allows
        self.onEvent = onEvent
    }

    /// False: it couldn't listen (the path is too long, the folder can't be written).
    @discardableResult
    func start() -> Bool {
        queue.sync {
            guard listener == nil else { return true }
            guard let s = UnixSocket.listen(at: path) else { return false }
            Self.makeNonBlocking(s)
            inode = Self.inode(path)
            let source = DispatchSource.makeReadSource(fileDescriptor: s, queue: queue)
            source.setEventHandler { [weak self] in self?.accept(s) }
            source.setCancelHandler { close(s) }
            listener = source
            source.resume()
            return true
        }
    }

    /// Everyone is let go and the socket file goes.
    func stop() {
        queue.sync {
            guard let source = listener else { return }
            source.cancel()
            listener = nil
            clients.values.forEach { $0.close() }
            clients = [:]
            if inode != 0, Self.inode(path) == inode { unlink(path) }
        }
    }

    /// Sends one line. `replacing`: instead of the last one sent this way, if that's still waiting.
    func send<T: Encodable>(_ event: T, to id: Int, replacing: Bool = false) {
        queue.async { [weak self] in
            guard let client = self?.clients[id], let line = RemoteWire.line(event), line.count <= RemoteWire.maxLine else { return }
            client.send(line, replacing: replacing)
        }
    }

    // MARK: Connections

    private func accept(_ s: Int32) {
        while true {
            let fd = Darwin.accept(s, nil, nil)
            if fd < 0 {
                if errno == EINTR || errno == ECONNABORTED { continue }
                // Out of descriptors: the caller stays in line, so look again in a moment, not at once.
                if errno != EAGAIN, let source = listener { rest(source) }
                return
            }
            guard clients.count < limits.clients else { close(fd); continue }
            Self.makeNonBlocking(fd)
            UnixSocket.ignoreSignals(fd)
            lastID += 1
            let id = lastID
            let client = Connection(fd: fd, queue: queue, limits: limits)
            client.onLine = { [weak self] in self?.received($0, from: id) }
            client.onClose = { [weak self] in self?.gone(id) }
            clients[id] = client
            client.start()
            queue.asyncAfter(deadline: .now() + limits.hello) { [weak self] in
                guard let client = self?.clients[id], !client.greeted else { return }
                client.close()
            }
        }
    }

    private func rest(_ source: DispatchSourceRead) {
        source.suspend()
        queue.asyncAfter(deadline: .now() + 1) { source.resume() }
    }

    private func received(_ line: Data, from id: Int) {
        guard let client = clients[id] else { return }
        let request = RemoteRequest.read(line)
        if client.greeted {
            if let request, request.known != nil { onEvent(.request(id, request)) }
            return
        }
        guard let request, request.known == .hello, allows(client.fd) else { client.close(); return }
        client.greeted = true
        onEvent(.hello(id, request, pid: RemoteCaller.pid(client.fd)))
    }

    private func gone(_ id: Int) {
        guard let client = clients.removeValue(forKey: id), client.greeted else { return }
        onEvent(.closed(id))
    }

    // MARK: Descriptors

    private static func makeNonBlocking(_ fd: Int32) {
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    }

    private static func inode(_ path: String) -> ino_t {
        var info = stat()
        return lstat(path, &info) == 0 ? info.st_ino : 0
    }
}

// MARK: - One connection

/// One app at the other end: its half-read line and what waits to be sent. Used on the server's queue only.
private final class Connection {
    let fd: Int32
    var greeted = false
    var onLine: (Data) -> Void = { _ in }
    var onClose: () -> Void = {}

    private struct Outgoing {
        var data: Data
        var sent = 0
        var replaceable: Bool
    }

    private let queue: DispatchQueue
    private let limits: RemoteServer.Limits
    private let reader: DispatchSourceRead
    private let writer: DispatchSourceWrite
    /// The writer runs only while something waits (a source left running would fire without end).
    private var writing = false
    private var closed = false
    private var incoming = Data()
    private var outbox: [Outgoing] = []
    private var waiting = 0
    /// Counts what was taken, to tell a slow reader from one that's stopped.
    private var progress = 0
    private var watching = false

    init(fd: Int32, queue: DispatchQueue, limits: RemoteServer.Limits) {
        self.fd = fd
        self.queue = queue
        self.limits = limits
        reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        writer = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
    }

    func start() {
        // The descriptor is closed once neither source can use it any more.
        let using = DispatchGroup()
        using.enter()
        using.enter()
        reader.setCancelHandler { using.leave() }
        writer.setCancelHandler { using.leave() }
        let fd = fd
        using.notify(queue: queue) { Darwin.close(fd) }
        reader.setEventHandler { [weak self] in self?.read() }
        writer.setEventHandler { [weak self] in self?.flush() }
        reader.resume()
    }

    func close() {
        guard !closed else { return }
        closed = true
        shutdown(fd, SHUT_RDWR)
        reader.cancel()
        writer.cancel()
        if !writing { writer.resume() }     // a suspended source never gets to its cancel handler
        outbox = []
        incoming = Data()
        onClose()
        onLine = { _ in }
        onClose = {}
    }

    // MARK: In

    private func read() {
        var buffer = [UInt8](repeating: 0, count: 64 << 10)
        // A bounded turn, so one client never keeps the others waiting; the source fires again.
        for _ in 0..<16 {
            guard !closed else { return }
            let n = Darwin.read(fd, &buffer, buffer.count)
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN { return }
            guard n > 0 else { close(); return }
            take(buffer[0..<n])
        }
    }

    private func take(_ bytes: ArraySlice<UInt8>) {
        var rest = bytes
        while !closed, let end = rest.firstIndex(of: 10) {
            incoming.append(contentsOf: rest[rest.startIndex..<end])
            rest = rest[(end + 1)...]
            let line = incoming
            incoming = Data()
            guard line.count <= RemoteWire.maxLine else { close(); return }
            if !line.isEmpty { onLine(line) }
        }
        guard !closed else { return }
        incoming.append(contentsOf: rest)
        if incoming.count > RemoteWire.maxLine { close() }
    }

    // MARK: Out

    func send(_ line: Data, replacing: Bool) {
        guard !closed else { return }
        if replacing, let i = outbox.firstIndex(where: { $0.replaceable && $0.sent == 0 }) {
            waiting -= outbox.remove(at: i).data.count
        }
        outbox.append(Outgoing(data: line, replaceable: replacing))
        waiting += line.count
        guard waiting <= limits.waiting else { close(); return }
        if !writing { flush() }
    }

    private func flush() {
        while !closed, var next = outbox.first {
            let n = next.data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + next.sent, $0.count - next.sent) }
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN { waitForRoom(); return }
            guard n > 0 else { close(); return }
            progress &+= n
            waiting -= n
            next.sent += n
            if next.sent < next.data.count { outbox[0] = next } else { outbox.removeFirst() }
        }
        if writing, !closed { writing = false; writer.suspend() }
    }

    private func waitForRoom() {
        if !writing { writing = true; writer.resume() }
        guard !watching else { return }
        watching = true
        watch(from: progress)
    }

    /// Looks again in a while, only as long as something waits.
    private func watch(from mark: Int) {
        queue.asyncAfter(deadline: .now() + limits.stall) { [weak self] in
            guard let self, !self.closed else { return }
            guard self.writing else { self.watching = false; return }
            if self.progress == mark { self.close() } else { self.watch(from: self.progress) }
        }
    }
}
