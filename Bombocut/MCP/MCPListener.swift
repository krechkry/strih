import Foundation
import Network

/// Mac: lets Claude (Claude Desktop, Claude Code) reach BOMBOCUT on this Mac. Off until the user switches it on
/// in Settings. Listens only on 127.0.0.1 (nothing from the network gets in), one JSON message per line, the
/// way MCP's stdio transport sends them. Claude starts `nc 127.0.0.1 <port>`, which passes the lines through.
@MainActor
final class MCPListener: ObservableObject {
    static let shared = MCPListener()

    /// The port Claude connects to (only on this Mac).
    static let port: UInt16 = 51740
    static let onKey = "mcpOn"

    /// Can this device do it at all (Mac only).
    static var available: Bool { Device.mac }

    /// The switch in Settings.
    static var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: onKey) }
        set { UserDefaults.standard.set(newValue, forKey: onKey) }
    }

    enum State: Equatable { case off, listening, failed(String) }
    @Published private(set) var state = State.off
    /// How many Claude connections are open right now.
    @Published private(set) var connected = 0

    private var listener: NWListener?
    private var connections: [ObjectIdentifier: Link] = [:]
    private let server = MCPServer()

    /// At launch: listens if the switch is on.
    func startIfOn() {
        if Self.available && Self.isOn { start() }
    }

    func setOn(_ on: Bool) {
        Self.isOn = on
        on ? start() : stop()
    }

    private func start() {
        guard Self.available, listener == nil else { return }
        do {
            let params = NWParameters.tcp
            params.requiredInterfaceType = .loopback
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: Self.port)!)
            let l = try NWListener(using: params)
            l.stateUpdateHandler = { [weak self] s in
                Task { @MainActor in self?.listenerChanged(s) }
            }
            l.newConnectionHandler = { [weak self] c in
                Task { @MainActor in self?.accept(c) }
            }
            listener = l
            l.start(queue: .main)
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    private func stop() {
        listener?.cancel()
        listener = nil
        for l in connections.values { l.close() }
        connections = [:]
        connected = 0
        state = .off
    }

    private func listenerChanged(_ s: NWListener.State) {
        switch s {
        case .ready: state = .listening
        case .failed(let e):
            state = .failed(e.debugDescription)
            listener?.cancel()
            listener = nil
        case .cancelled: if case .failed = state {} else { state = .off }
        default: break
        }
    }

    private func accept(_ c: NWConnection) {
        // only this Mac (the listener is on loopback already; this is a second lock)
        if case .hostPort(let host, _) = c.endpoint, !Self.isLoopback(host) { c.cancel(); return }
        let link = Link(c, server: server) { [weak self] l in self?.closed(l) }
        connections[ObjectIdentifier(link)] = link
        connected = connections.count
        link.start()
    }

    private func closed(_ l: Link) {
        connections[ObjectIdentifier(l)] = nil
        connected = connections.count
    }

    private static func isLoopback(_ h: NWEndpoint.Host) -> Bool {
        switch h {
        case .ipv4(let a): return a == .loopback
        case .ipv6(let a): return a == .loopback
        case .name(let n, _): return n == "localhost"
        @unknown default: return false
        }
    }

    /// The command Claude runs to reach BOMBOCUT.
    static var command: (path: String, args: [String]) { ("/usr/bin/nc", ["127.0.0.1", String(port)]) }

    /// For Claude Desktop: Settings > Developer > Edit Config, this goes into `claude_desktop_config.json`.
    static var desktopConfig: String {
        """
        {
          "mcpServers": {
            "bombocut": {
              "command": "\(command.path)",
              "args": ["\(command.args.joined(separator: "\", \""))"]
            }
          }
        }
        """
    }

    /// For Claude Code (Terminal).
    static var codeCommand: String {
        "claude mcp add bombocut -- \(command.path) \(command.args.joined(separator: " "))"
    }
}

/// One Claude connection: lines in, replies out, in order.
@MainActor
private final class Link {
    private let c: NWConnection
    private let server: MCPServer
    private let onClose: (Link) -> Void
    private var buffer = Data()
    private var queue: [Data] = []
    private var busy = false
    private var done = false
    /// Max size of one message (a whole project's captions fit easily).
    private static let maxLine = 8 * 1024 * 1024

    init(_ c: NWConnection, server: MCPServer, onClose: @escaping (Link) -> Void) {
        self.c = c
        self.server = server
        self.onClose = onClose
    }

    func start() {
        c.stateUpdateHandler = { [weak self] s in
            switch s {
            case .failed, .cancelled: Task { @MainActor in self?.finish() }
            default: break
            }
        }
        c.start(queue: .main)
        receive()
    }

    func close() {
        done = true
        c.cancel()
    }

    private func finish() {
        guard !done else { return }
        done = true
        onClose(self)
    }

    private func receive() {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, complete, error in
            Task { @MainActor in
                guard let self else { return }
                if let data, !data.isEmpty { self.got(data) }
                if complete || error != nil { self.c.cancel(); self.finish() } else if !self.done { self.receive() }
            }
        }
    }

    private func got(_ data: Data) {
        buffer.append(data)
        while let nl = buffer.firstIndex(of: 0x0A) {
            var line = buffer[buffer.startIndex..<nl]
            buffer = Data(buffer[buffer.index(after: nl)...])
            if line.last == 0x0D { line = line.dropLast() }
            guard !line.isEmpty else { continue }
            // a web page sending a request to this port: not Claude, drop it
            if Self.looksLikeHTTP(line) { close(); finish(); return }
            queue.append(Data(line))
        }
        if buffer.count > Self.maxLine { close(); finish(); return }
        pump()
    }

    /// One message at a time, so replies go out in the order the questions came.
    private func pump() {
        guard !busy, !done, !queue.isEmpty else { return }
        busy = true
        let line = queue.removeFirst()
        Task { @MainActor in
            if let reply = await server.handle(line), !done {
                var out = reply
                out.append(0x0A)
                c.send(content: out, completion: .contentProcessed { _ in })
            }
            busy = false
            pump()
        }
    }

    private static func looksLikeHTTP(_ line: Data) -> Bool {
        let head = String(decoding: line.prefix(8), as: UTF8.self)
        return ["GET ", "POST ", "PUT ", "HEAD ", "OPTIONS", "DELETE ", "PATCH ", "CONNECT"].contains { head.hasPrefix($0) }
    }
}
