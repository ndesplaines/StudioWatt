import Foundation
import Network
import Combine
import Darwin

// MARK: - Pure logic (unit-tested)

/// Rules for the LAN gateway: who may connect, what they may call, and how requests are rewritten.
enum ShareLogic {
    /// Private/local addresses only: RFC 1918, loopback, link-local, IPv6 ULA/link-local,
    /// and (optionally) Tailscale's 100.64.0.0/10 CGNAT range.
    static func isPrivate(_ bytes: [UInt8], allowTailscale: Bool) -> Bool {
        if bytes.count == 4 { return isPrivateV4(bytes, allowTailscale: allowTailscale) }
        guard bytes.count == 16 else { return false }
        if bytes[0..<10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xFF && bytes[11] == 0xFF {   // ::ffff:a.b.c.d
            return isPrivateV4(Array(bytes[12..<16]), allowTailscale: allowTailscale)
        }
        if bytes[0..<15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return true }             // ::1
        if bytes[0] == 0xFE && (bytes[1] & 0xC0) == 0x80 { return true }                       // fe80::/10
        if (bytes[0] & 0xFE) == 0xFC { return true }                                            // fc00::/7
        return false
    }

    static func isPrivateV4(_ b: [UInt8], allowTailscale: Bool) -> Bool {
        guard b.count == 4 else { return false }
        switch (b[0], b[1]) {
        case (10, _), (127, _): return true
        case (172, 16...31): return true
        case (192, 168): return true
        case (169, 254): return true
        case (100, 64...127): return allowTailscale
        default: return false
        }
    }

    /// Only the OpenAI-compatible API is exposed. Server admin endpoints (/slots, /props, /api/...) are not.
    static func isAllowedPath(method: String, path: String) -> Bool {
        let p = String(path.split(separator: "?", maxSplits: 1).first ?? "")
        guard !p.contains(".."), !p.contains("%2e"), !p.contains("%2E") else { return false }
        switch method {
        case "GET": return p == "/health" || p == "/v1/health" || p.hasPrefix("/v1/")
        case "POST", "OPTIONS": return p.hasPrefix("/v1/")
        default: return false
        }
    }

    struct RequestHead: Equatable {
        var method: String
        var target: String
        var headers: [Header]
        struct Header: Equatable { var name: String; var value: String }

        func value(_ name: String) -> String? {
            headers.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.value
        }
    }

    static func parseHead(_ data: Data) -> RequestHead? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        var lines = text.components(separatedBy: "\r\n")
        guard !lines.isEmpty else { return nil }
        let start = lines.removeFirst().split(separator: " ")
        guard start.count == 3, start[2].hasPrefix("HTTP/1.") else { return nil }
        var headers: [RequestHead.Header] = []
        for line in lines where !line.isEmpty {
            guard let colon = line.firstIndex(of: ":") else { return nil }
            headers.append(.init(name: line[..<colon].trimmingCharacters(in: .whitespaces),
                                 value: line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)))
        }
        return RequestHead(method: String(start[0]), target: String(start[1]), headers: headers)
    }

    /// Key presented by the client: `Authorization: Bearer …` (OpenAI style) or `x-api-key` (Anthropic style).
    static func presentedKey(_ head: RequestHead) -> String? {
        if let auth = head.value("Authorization"), auth.lowercased().hasPrefix("bearer ") {
            return String(auth.dropFirst(7)).trimmingCharacters(in: .whitespaces)
        }
        return head.value("x-api-key")
    }

    static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        var diff: UInt8 = x.count == y.count ? 0 : 1
        for i in 0..<max(x.count, y.count) {
            diff |= (i < x.count ? x[i] : 0) ^ (i < y.count ? y[i] : 0)
        }
        return diff == 0
    }

    static let droppedHeaders: Set<String> = ["authorization", "x-api-key", "host", "connection", "keep-alive",
                                              "proxy-connection", "proxy-authorization", "te", "upgrade"]

    /// Rewrites the client's request for the loopback server: swaps the network key for the server's own
    /// key, pins Host, and forces one request per connection so every request is authenticated.
    static func upstreamHead(_ head: RequestHead, port: Int, key: String?) -> Data {
        var lines = ["\(head.method) \(head.target) HTTP/1.1"]
        for h in head.headers where !droppedHeaders.contains(h.name.lowercased()) { lines.append("\(h.name): \(h.value)") }
        lines.append("Host: 127.0.0.1:\(port)")
        if let key, !key.isEmpty { lines.append("Authorization: Bearer \(key)") }
        lines.append("Connection: close")
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    static func errorResponse(status: Int, message: String, extraHeaders: [String] = []) -> Data {
        let reasons = [204: "No Content", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden",
                       431: "Request Header Fields Too Large", 503: "Service Unavailable"]
        let escaped = message.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let body = status == 204 ? "" : "{\"error\":{\"message\":\"\(escaped)\",\"type\":\"studiowatt_gateway\",\"code\":\(status)}}"
        var lines = ["HTTP/1.1 \(status) \(reasons[status] ?? "Error")",
                     "Content-Type: application/json",
                     "Content-Length: \(body.utf8.count)",
                     "Connection: close"]
        lines += extraHeaders
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n" + body).utf8)
    }
}

// MARK: - Network addresses

enum NetworkInfo {
    struct Address: Hashable {
        var interface: String
        var ip: String
        var isTailscale: Bool
    }

    /// Private IPv4 addresses of active interfaces (Wi-Fi/Ethernet first, then Tailscale).
    static func addresses(includeTailscale: Bool) -> [Address] {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return [] }
        defer { freeifaddrs(head) }
        var out: [Address] = []
        var cursor: UnsafeMutablePointer<ifaddrs>? = first
        while let ifa = cursor {
            defer { cursor = ifa.pointee.ifa_next }
            let flags = Int32(ifa.pointee.ifa_flags)
            guard let sa = ifa.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  flags & IFF_UP != 0, flags & IFF_RUNNING != 0, flags & IFF_LOOPBACK == 0 else { continue }
            let name = String(cString: ifa.pointee.ifa_name)
            let bytes: [UInt8] = sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) {
                withUnsafeBytes(of: $0.pointee.sin_addr.s_addr) { Array($0) }
            }
            let tailscale = bytes[0] == 100 && (64...127).contains(bytes[1])
            guard ShareLogic.isPrivateV4(bytes, allowTailscale: includeTailscale), tailscale || name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            out.append(Address(interface: name, ip: bytes.map(String.init).joined(separator: "."), isTailscale: tailscale))
        }
        return out.sorted { a, b in
            if a.isTailscale != b.isTailscale { return !a.isTailscale }
            return a.interface < b.interface
        }
    }

    /// Bonjour host name, e.g. "Nathans-Mac-Studio.local".
    static var hostname: String {
        let raw = SystemInfo.sysctlString("kern.hostname") ?? "localhost"
        return raw.contains(".") ? raw : raw + ".local"
    }

    static func firewallEnabled() -> Bool {
        Shell.run("/usr/libexec/ApplicationFirewall/socketfilterfw", ["--getglobalstate"]).output.lowercased().contains("enabled")
    }
}

// MARK: - Streaming reverse proxy (Network.framework)

/// Authenticated LAN gateway in front of a loopback-only model server. Streams responses (SSE) as they arrive.
final class ShareProxy {
    struct Upstream: Equatable {
        var port: Int
        var key: String?
    }

    struct Stats: Equatable {
        var requests = 0
        var rejected = 0
        var active = 0
        var bytesIn: UInt64 = 0
        var bytesOut: UInt64 = 0
        var clients: [String: Date] = [:]
        var recentDevices: Int { clients.values.filter { Date().timeIntervalSince($0) < 600 }.count }
    }

    var onStats: ((Stats) -> Void)?
    var onState: ((NWListener.State) -> Void)?
    var onUpstreamUnavailable: (() -> Void)?

    private let queue = DispatchQueue(label: "studiowatt.share", qos: .userInitiated)
    private var listener: NWListener?          // main thread only
    private var upstream: Upstream?            // queue only
    private var key = ""                        // queue only
    private var allowTailscale = true           // queue only
    private var stats = Stats()                 // queue only
    private var lastPublish = Date.distantPast  // queue only
    private var boundPort: UInt16?              // queue only
    private static let maxConnections = 32

    private final class Session {
        let client: NWConnection
        let ip: String
        var server: NWConnection?
        var closed = false
        init(client: NWConnection, ip: String) { self.client = client; self.ip = ip }
    }

    func configure(upstream: Upstream?, key: String, allowTailscale: Bool) {
        queue.async {
            self.upstream = upstream
            self.key = key
            self.allowTailscale = allowTailscale
        }
    }

    func start(port: UInt16) throws {
        stop()
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let nwPort: NWEndpoint.Port = port == 0 ? .any : (NWEndpoint.Port(rawValue: port) ?? .any)
        let l = try NWListener(using: params, on: nwPort)
        l.newConnectionHandler = { [weak self] in self?.accept($0) }
        l.stateUpdateHandler = { [weak self, weak l] state in
            if case .ready = state { self?.boundPort = l?.port?.rawValue }
            DispatchQueue.main.async { self?.onState?(state) }
        }
        listener = l
        l.start(queue: queue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
        queue.async { self.boundPort = nil }
    }

    /// Port actually bound (useful when started on port 0).
    func currentPort() -> UInt16? { queue.sync { boundPort } }

    // MARK: Connection handling (all on `queue`)

    private func accept(_ client: NWConnection) {
        guard case let .hostPort(host, _) = client.endpoint, let bytes = Self.bytes(host),
              ShareLogic.isPrivate(bytes, allowTailscale: allowTailscale) else {
            stats.rejected += 1
            publish(force: true)
            client.cancel()
            return
        }
        let session = Session(client: client, ip: Self.describe(host))
        client.start(queue: queue)
        stats.active += 1
        publish(force: true)
        if stats.active > Self.maxConnections {
            reply(session, 503, "Too many concurrent requests – try again shortly.", extra: ["Retry-After: 5"])
            return
        }
        readHead(session, buffer: Data())
    }

    private func readHead(_ s: Session, buffer: Data) {
        s.client.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, !s.closed else { return }
            var buf = buffer
            if let data { buf.append(data) }
            if let r = buf.range(of: Data([13, 10, 13, 10])) {
                self.route(s, head: buf.subdata(in: 0..<r.lowerBound), body: buf.subdata(in: r.upperBound..<buf.count))
            } else if error != nil || done {
                self.close(s)
            } else if buf.count > 64 * 1024 {
                self.reply(s, 431, "Request headers too large")
            } else {
                self.readHead(s, buffer: buf)
            }
        }
    }

    private func route(_ s: Session, head raw: Data, body: Data) {
        guard let head = ShareLogic.parseHead(raw) else { return reply(s, 400, "Malformed HTTP request") }
        if head.method == "OPTIONS" { return reply(s, 204, "") }
        guard !key.isEmpty, let presented = ShareLogic.presentedKey(head), ShareLogic.constantTimeEquals(presented, key) else {
            stats.rejected += 1
            return reply(s, 401, "Invalid or missing API key. Use the network key shown in the host's StudioWatt widget.")
        }
        guard ShareLogic.isAllowedPath(method: head.method, path: head.target) else {
            return reply(s, 403, "Only the OpenAI-compatible /v1 API is shared.")
        }
        stats.requests += 1
        stats.clients[s.ip] = Date()
        publish(force: true)
        guard let up = upstream, let port = NWEndpoint.Port(rawValue: UInt16(clamping: up.port)) else {
            DispatchQueue.main.async { self.onUpstreamUnavailable?() }
            return reply(s, 503, "No model is awake on the host. StudioWatt is waking it – retry in about 30 seconds.", extra: ["Retry-After: 30"])
        }

        let server = NWConnection(host: "127.0.0.1", port: port, using: .tcp)
        s.server = server
        server.stateUpdateHandler = { [weak self] state in
            guard let self, !s.closed else { return }
            switch state {
            case .ready:
                server.stateUpdateHandler = nil
                let out = ShareLogic.upstreamHead(head, port: up.port, key: up.key) + body
                self.stats.bytesIn += UInt64(body.count)
                server.send(content: out, completion: .contentProcessed { error in
                    guard error == nil else { return self.close(s) }
                    self.pump(s, from: s.client, to: server, towardServer: true)
                    self.pump(s, from: server, to: s.client, towardServer: false)
                })
            case .waiting, .failed:
                server.stateUpdateHandler = nil
                DispatchQueue.main.async { self.onUpstreamUnavailable?() }
                self.reply(s, 503, "The model is asleep or still loading. StudioWatt is waking it – retry in about 30 seconds.", extra: ["Retry-After: 30"])
            default:
                break
            }
        }
        server.start(queue: queue)
    }

    private func pump(_ s: Session, from: NWConnection, to: NWConnection, towardServer: Bool) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, !s.closed else { return }
            if let data, !data.isEmpty {
                if towardServer { self.stats.bytesIn += UInt64(data.count) } else { self.stats.bytesOut += UInt64(data.count) }
                self.publish(force: false)
                to.send(content: data, completion: .contentProcessed { sendError in
                    guard sendError == nil else { return self.close(s) }
                    if done { self.finish(s, towardServer: towardServer, to: to) }
                    else { self.pump(s, from: from, to: to, towardServer: towardServer) }
                })
            } else if error != nil {
                self.close(s)
            } else if done {
                self.finish(s, towardServer: towardServer, to: to)
            } else {
                self.pump(s, from: from, to: to, towardServer: towardServer)
            }
        }
    }

    /// One direction reached EOF. Client EOF → half-close toward the server; server EOF → response done.
    private func finish(_ s: Session, towardServer: Bool, to: NWConnection) {
        to.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            if !towardServer { self?.close(s) }
        })
    }

    private func reply(_ s: Session, _ status: Int, _ message: String, extra: [String] = []) {
        let data = ShareLogic.errorResponse(status: status, message: message, extraHeaders: extra)
        s.client.send(content: data, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self] _ in
            self?.close(s)
        })
    }

    private func close(_ s: Session) {
        guard !s.closed else { return }
        s.closed = true
        s.server?.cancel()
        s.client.cancel()
        stats.active = max(stats.active - 1, 0)
        publish(force: true)
    }

    private func publish(force: Bool) {
        let now = Date()
        guard force || now.timeIntervalSince(lastPublish) > 0.5 else { return }
        lastPublish = now
        let snapshot = stats
        DispatchQueue.main.async { [weak self] in self?.onStats?(snapshot) }
    }

    private static func bytes(_ host: NWEndpoint.Host) -> [UInt8]? {
        switch host {
        case .ipv4(let a): return [UInt8](a.rawValue)
        case .ipv6(let a): return [UInt8](a.rawValue)
        default: return nil
        }
    }

    private static func describe(_ host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let a): return "\(a)"
        case .ipv6(let a): return "\(a)"
        case .name(let n, _): return n
        @unknown default: return "unknown"
        }
    }
}

// MARK: - Controller (main thread)

/// Turns LAN sharing on/off, keeps the gateway pointed at the selected model, and publishes status for the UI.
final class ShareController: ObservableObject {
    @Published private(set) var isSharing = false
    @Published private(set) var status = "Off"
    @Published private(set) var stats = ShareProxy.Stats()
    @Published private(set) var addresses: [NetworkInfo.Address] = []
    @Published private(set) var networkKey: String
    @Published private(set) var firewallEnabled = false
    @Published private(set) var upstreamAvailable = false

    private let proxy = ShareProxy()
    private let control: ModelController
    private var cancellables = Set<AnyCancellable>()

    init(control: ModelController) {
        self.control = control
        networkKey = KeyVault.networkKey()
        proxy.onStats = { [weak self] in self?.stats = $0 }
        proxy.onState = { [weak self] in self?.handle($0) }
        proxy.onUpstreamUnavailable = { [weak self] in self?.wakeOnRequest() }
        control.$rows.receive(on: RunLoop.main).sink { [weak self] _ in self?.syncUpstream() }.store(in: &cancellables)
        control.$selectedRowID.receive(on: RunLoop.main).sink { [weak self] _ in self?.syncUpstream() }.store(in: &cancellables)
        refreshEnvironment()
        intended = Prefs.shareEnabled
        if intended { start() }
    }

    var port: Int { Prefs.sharePort }
    var primaryURL: String? { addresses.first.map { "http://\($0.ip):\(port)/v1" } }
    var hostnameURL: String { "http://\(NetworkInfo.hostname):\(port)/v1" }

    private var intended = false

    func setSharing(_ on: Bool) {
        intended = on
        UserDefaults.standard.set(on, forKey: Prefs.Key.shareEnabled)
        on ? start() : stop()
    }

    /// Follows the saved preference (e.g. changed from Settings, the menu bar or `defaults write`).
    func syncWithPrefs() {
        guard Prefs.shareEnabled != intended else { return }
        intended = Prefs.shareEnabled
        intended ? start() : stop()
    }

    func start() {
        syncUpstream()
        do {
            try proxy.start(port: UInt16(clamping: port))
            isSharing = true
            status = "Starting…"
        } catch {
            isSharing = false
            status = "Couldn't start: \(error.localizedDescription)"
        }
        refreshEnvironment()
    }

    func stop() {
        proxy.stop()
        isSharing = false
        status = "Off"
    }

    /// Restart on a new port (Settings).
    func restartIfSharing() { if isSharing { start() } }

    func rotateKey() {
        networkKey = KeyVault.networkKey(regenerate: true)
        syncUpstream()
    }

    func refreshEnvironment() {
        addresses = NetworkInfo.addresses(includeTailscale: Prefs.shareAllowTailscale)
        DispatchQueue.global(qos: .utility).async {
            let on = NetworkInfo.firewallEnabled()
            DispatchQueue.main.async { self.firewallEnabled = on }
        }
    }

    private func syncUpstream() {
        let row = control.selectedRow
        let access = row.flatMap(ModelControlLogic.access(for:))
        let up: ShareProxy.Upstream? = (row?.isAwake == true) ? access?.upstreamPort.map { ShareProxy.Upstream(port: $0, key: access?.key) } : nil
        if upstreamAvailable != (up != nil) { upstreamAvailable = up != nil }
        proxy.configure(upstream: up, key: networkKey, allowTailscale: Prefs.shareAllowTailscale)
    }

    private func handle(_ state: NWListener.State) {
        switch state {
        case .ready:
            status = "Sharing"
            isSharing = true
        case .failed(let error):
            status = error == .posix(.EADDRINUSE) ? "Port \(port) is already in use – choose another in Settings" : "Stopped: \(error.localizedDescription)"
            isSharing = false
            proxy.stop()
        case .cancelled:
            if !Prefs.shareEnabled { status = "Off" }
        default:
            break
        }
    }

    /// A network client asked for a sleeping model: wake the selected model if it has a profile.
    private func wakeOnRequest() {
        guard Prefs.shareWakeOnRequest, let row = control.selectedRow, !row.isAwake, let p = row.profile else { return }
        control.wake(p)
    }
}
