import Foundation
import Network

// =============================================================================
//  EgressProxy.swift
//  ---------------------------------------------------------------------------
//  The only way out of the sandbox to the network. The sandbox profile allows
//  outbound connections to this proxy's loopback port and nothing else, and
//  the process is told about it through HTTP_PROXY / HTTPS_PROXY. The proxy
//  passes CONNECT tunnels (HTTPS) and plain HTTP requests to granted hosts
//  only, and records every host it refused so CLU can ask for exactly that.
//  A tool that ignores the proxy settings simply can't connect.
//
//  One proxy per action; it stops when the action ends.
// =============================================================================

final class EgressProxy: @unchecked Sendable {

    enum ProxyError: LocalizedError {
        case couldNotStart(String)
        var errorDescription: String? {
            if case .couldNotStart(let why) = self { return "CLU's network proxy couldn't start: \(why)" }
            return nil
        }
    }

    private let allowed: [String]
    private let queue = DispatchQueue(label: "clu.egress-proxy")
    private let lock = NSLock()
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]   // touched on `queue` only
    private var denied: [String] = []
    private var used: [String] = []

    private(set) var port: UInt16 = 0

    /// - Parameter allowedHosts: host patterns from network capabilities.
    init(allowedHosts: [String]) {
        allowed = allowedHosts.map(HostPattern.normalize)
    }

    /// Hosts the action tried to reach without a grant, in order, unique.
    var deniedHosts: [String] { lock.withLock { denied } }
    /// Granted hosts the action actually connected to.
    var usedHosts: [String] { lock.withLock { used } }

    func isAllowed(_ hostPort: String) -> Bool {
        allowed.contains { HostPattern.matches(pattern: $0, host: hostPort) }
    }

    // MARK: Lifecycle

    @discardableResult
    func start() throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        parameters.allowLocalEndpointReuse = true
        let listener: NWListener
        do { listener = try NWListener(using: parameters) } catch {
            throw ProxyError.couldNotStart(error.localizedDescription)
        }
        let ready = DispatchSemaphore(value: 0)
        let failure = Box<String?>(nil)
        listener.stateUpdateHandler = { state in
            switch state {
            case .ready: ready.signal()
            case .failed(let error): failure.value = error.localizedDescription; ready.signal()
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: queue)
        if ready.wait(timeout: .now() + 5) == .timedOut {
            listener.cancel()
            throw ProxyError.couldNotStart("timed out")
        }
        if let why = failure.value { listener.cancel(); throw ProxyError.couldNotStart(why) }
        guard let port = listener.port?.rawValue, port != 0 else {
            listener.cancel()
            throw ProxyError.couldNotStart("no port")
        }
        self.listener = listener
        self.port = port
        return port
    }

    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            for connection in connections.values { connection.cancel() }
            connections.removeAll()
        }
    }

    // MARK: Connections

    private func track(_ connection: NWConnection) {
        connections[ObjectIdentifier(connection)] = connection
    }

    private func close(_ connections: NWConnection...) {
        for connection in connections {
            connection.cancel()
            connections.removeValue(forKey: ObjectIdentifier(connection))
        }
    }

    private func accept(_ client: NWConnection) {
        track(client)
        client.start(queue: queue)
        readHead(client, buffer: Data())
    }

    private func readHead(_ client: NWConnection, buffer: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.handle(client, head: Data(buffer[..<end.upperBound]), rest: Data(buffer[end.upperBound...]))
            } else if buffer.count > 32_768 || isComplete || error != nil {
                self.close(client)
            } else {
                self.readHead(client, buffer: buffer)
            }
        }
    }

    /// Parses the request line; returns (method, host, port, head to forward).
    static func parse(head: Data) -> (method: String, host: String, port: Int, forward: Data?)? {
        guard let text = String(data: head, encoding: .utf8) ?? String(data: head, encoding: .isoLatin1) else { return nil }
        var lines = text.components(separatedBy: "\r\n")
        let parts = lines[0].split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 3 else { return nil }
        let method = parts[0].uppercased()
        if method == "CONNECT" {
            let (host, port) = HostPattern.split(parts[1])
            guard !host.isEmpty else { return nil }
            return (method, host, port ?? 443, nil)
        }
        // Plain HTTP through a proxy uses an absolute URL: GET http://host/path HTTP/1.1
        guard let url = URL(string: parts[1]), url.scheme?.lowercased() == "http", let host = url.host else { return nil }
        let port = url.port ?? 80
        var path = url.path.isEmpty ? "/" : url.path
        if let query = url.query { path += "?" + query }
        lines[0] = "\(method) \(path) \(parts[2])"
        // Proxy-only headers aren't passed on.
        lines = lines.filter { !$0.lowercased().hasPrefix("proxy-") }
        return (method, host, port, Data(lines.joined(separator: "\r\n").utf8))
    }

    private func handle(_ client: NWConnection, head: Data, rest: Data) {
        guard let request = Self.parse(head: head) else {
            reply(client, status: "400 Bad Request", body: "CLU's proxy only handles HTTP and HTTPS.")
            return
        }
        let hostKey = (request.port == 80 || request.port == 443) ? request.host : "\(request.host):\(request.port)"
        guard isAllowed("\(request.host):\(request.port)") else {
            lock.withLock { if !denied.contains(hostKey) { denied.append(hostKey) } }
            reply(client, status: "403 Forbidden",
                  body: "CLU blocked a connection to \(hostKey): it isn't in this action's network grant.")
            return
        }
        lock.withLock { if !used.contains(hostKey) { used.append(hostKey) } }

        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: request.port)) else {
            reply(client, status: "400 Bad Request", body: "Bad port.")
            return
        }
        let upstream = NWConnection(host: NWEndpoint.Host(request.host), port: port, using: .tcp)
        track(upstream)
        let started = Box(false)
        upstream.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                guard !started.value else { return }
                started.value = true
                if request.method == "CONNECT" {
                    client.send(content: Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8),
                                completion: .contentProcessed { _ in })
                    if !rest.isEmpty { upstream.send(content: rest, completion: .contentProcessed { _ in }) }
                } else {
                    upstream.send(content: (request.forward ?? Data()) + rest, completion: .contentProcessed { _ in })
                }
                self.pipe(from: client, to: upstream)
                self.pipe(from: upstream, to: client)
            case .failed, .waiting:
                guard !started.value else { self.close(client, upstream); return }
                started.value = true
                self.reply(client, status: "502 Bad Gateway", body: "CLU couldn't reach \(hostKey).")
                self.close(upstream)
            default:
                break
            }
        }
        upstream.start(queue: queue)
    }

    private func pipe(from source: NWConnection, to destination: NWConnection) {
        source.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                destination.send(content: data, completion: .contentProcessed { sendError in
                    if sendError != nil || isComplete { self.close(source, destination) }
                    else { self.pipe(from: source, to: destination) }
                })
            } else if isComplete || error != nil {
                self.close(source, destination)
            } else {
                self.pipe(from: source, to: destination)
            }
        }
    }

    private func reply(_ client: NWConnection, status: String, body: String) {
        let response = "HTTP/1.1 \(status)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
        client.send(content: Data(response.utf8), completion: .contentProcessed { [weak self] _ in
            self?.close(client)
        })
    }
}

/// A mutable value shared with callbacks on the proxy's own queue.
final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}
