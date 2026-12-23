//  RemoteHub.swift — who's connected to the remote and what each was sent last. A state goes out when it
//  differs from the last one: changes that come together are looked at once, at most ten times a second,
//  and with nobody connected nothing is looked at. Main thread. No AppKit: tools/remote-selftest.

import Foundation

final class RemoteHub {
    struct Client: Equatable {
        let id: Int
        var name: String
        var version: String
        let pid: pid_t
        /// It shows DotStudio's controls instead of the menu bar item.
        var holdsMenu: Bool
        fileprivate var sent: RemoteState?

        static func == (a: Client, b: Client) -> Bool {
            a.id == b.id && a.name == b.name && a.version == b.version && a.holdsMenu == b.holdsMenu
        }
    }

    /// In the order they came.
    private(set) var clients: [Client] = []
    var holdsMenu: Bool { clients.contains(where: \.holdsMenu) }

    /// Reads the whole state.
    var state: () -> RemoteState = { RemoteState() }
    /// Someone is about to be answered: what may have changed without saying so is looked at again.
    var refresh: () -> Void = {}
    /// An op that isn't about the connection itself.
    var onRequest: (RemoteOp, RemoteRequest, Client) -> Void = { _, _, _ in }
    /// `clients` changed. The one that left, if one did.
    var onClients: (Client?) -> Void = { _ in }

    private let appVersion: String
    private let interval: TimeInterval
    private var server: RemoteServer!
    private var scheduled = false

    init(store: URL, appVersion: String, interval: TimeInterval = 0.1, limits: RemoteServer.Limits = .init(),
         allows: @escaping (Int32) -> Bool) {
        self.appVersion = appVersion
        self.interval = interval
        server = RemoteServer(path: RemoteWire.socketURL(store).path, limits: limits, allows: allows) { [weak self] event in
            DispatchQueue.main.async { self?.handle(event) }
        }
    }

    @discardableResult
    func start() -> Bool { server.start() }

    func stop() {
        server.stop()
        clients = []
    }

    // MARK: State

    /// Something the state shows may have changed (or is about to: objectWillChange).
    func changed() {
        guard !clients.isEmpty, !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) { [weak self] in
            self?.scheduled = false
            self?.push()
        }
    }

    private func push() {
        guard !clients.isEmpty else { return }
        let now = state()
        for i in clients.indices where clients[i].sent != now {
            clients[i].sent = now
            server.send(now, to: clients[i].id, replacing: true)
        }
    }

    // MARK: To one client

    func send(_ still: RemoteStill, to id: Int) { server.send(still, to: id) }

    func fail(_ op: RemoteOp, _ message: String, to id: Int) {
        server.send(RemoteFailure(op: op.rawValue, message: message), to: id)
    }

    // MARK: From the server

    private func handle(_ event: RemoteServer.Event) {
        switch event {
        case .hello(let id, let request, let pid):
            clients.append(Client(id: id, name: "", version: "", pid: pid, holdsMenu: false))
            greet(id, request)
        case .request(let id, let request):
            guard let i = clients.firstIndex(where: { $0.id == id }), let op = request.known else { return }
            switch op {
            case .hello:
                greet(id, request)
            case .holdMenu:
                guard let on = request.on, on != clients[i].holdsMenu else { return }
                clients[i].holdsMenu = on
                onClients(nil)
            default:
                refresh()
                onRequest(op, request, clients[i])
                changed()
            }
        case .closed(let id):
            guard let i = clients.firstIndex(where: { $0.id == id }) else { return }
            onClients(clients.remove(at: i))
        }
    }

    private func greet(_ id: Int, _ request: RemoteRequest) {
        guard let i = clients.firstIndex(where: { $0.id == id }) else { return }
        clients[i].name = request.client ?? ""
        clients[i].version = request.version ?? ""
        clients[i].holdsMenu = request.holdsMenu ?? false
        server.send(RemoteWelcome(version: appVersion), to: id)
        onClients(nil)
        refresh()
        let now = state()
        guard let i = clients.firstIndex(where: { $0.id == id }) else { return }
        clients[i].sent = now
        server.send(now, to: id, replacing: true)
    }
}
