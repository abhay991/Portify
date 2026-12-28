import Foundation
import Network

/// Carries one browser connection to a dev server and back.
///
/// Each connection serves one request: Portify asks both sides to close afterwards, so the browser
/// opens a new connection for the next one instead of waiting on this one. WebSocket upgrades stay
/// open. After the request head, bytes are passed along in both directions without being parsed.
///
/// All state is only touched on `queue`, which both connections also use for their callbacks.
final class ProxySession: @unchecked Sendable {
    private static let maxHeadSize = 64 * 1024
    private static let chunkSize = 256 * 1024
    private static let connectTimeout: TimeInterval = 30

    private let inbound: NWConnection
    private let router: ProxyRouter
    private let isSecure: Bool
    private let onClose: @Sendable () -> Void
    private let queue = DispatchQueue(label: "com.portify.proxy-session", qos: .userInitiated)

    private var outbound: NWConnection?
    private var received = Data()
    private var isClosed = false

    init(inbound: NWConnection, router: ProxyRouter, isSecure: Bool = false, onClose: @escaping @Sendable () -> Void) {
        self.inbound = inbound
        self.router = router
        self.isSecure = isSecure
        self.onClose = onClose
    }

    static func tcpParameters(tls: NWProtocolTLS.Options? = nil) -> NWParameters {
        let options = NWProtocolTCP.Options()
        options.noDelay = true
        return NWParameters(tls: tls, tcp: options)
    }

    func start() {
        inbound.stateUpdateHandler = { state in
            switch state {
            case .failed, .cancelled: self.close()
            default: break
            }
        }
        inbound.start(queue: queue)
        receiveHead()
    }

    // MARK: - Request

    /// A request head can arrive in several pieces, so keep reading until it is complete.
    private func receiveHead() {
        inbound.receive(minimumIncompleteLength: 1, maximumLength: Self.maxHeadSize) { data, _, isComplete, error in
            guard !self.isClosed else { return }
            if let data { self.received.append(data) }

            if self.received.firstRange(of: Data("\r\n\r\n".utf8)) != nil {
                self.route()
            } else if self.received.count >= Self.maxHeadSize {
                self.fail(431, "Request Header Fields Too Large")
            } else if isComplete || error != nil {
                self.close()
            } else {
                self.receiveHead()
            }
        }
    }

    private func route() {
        guard let request = HTTPRequestHead.parse(from: received) else {
            return fail(400, "Bad Request")
        }
        guard let host = request.host else {
            return fail(400, "Bad Request", body: "Missing Host header")
        }
        let message = Self.forwardedRequest(received, request: request, host: host, isSecure: isSecure)
        received = Data()

        Task {
            let route = await router.lookupRoute(for: host)
            queue.async {
                guard !self.isClosed else { return }
                guard let route else {
                    return self.fail(404, "Not Found", body: "No route for host '\(host)'")
                }
                // Some dev servers listen only on IPv6 loopback.
                let fallback = ["127.0.0.1", "localhost"].contains(route.host) ? ["::1"] : []
                self.connect(to: [route.host] + fallback, port: route.port, sending: message)
            }
        }
    }

    private func connect(to hosts: [String], port: UInt16, sending message: Data) {
        guard let host = hosts.first, let endpointPort = NWEndpoint.Port(rawValue: port) else {
            return fail(502, "Bad Gateway", body: "Nothing is answering on port \(port). Is your dev server running?")
        }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: endpointPort, using: Self.tcpParameters())
        outbound = connection
        var isConnected = false

        let tryNext = {
            guard !self.isClosed, !isConnected, self.outbound === connection else { return }
            connection.stateUpdateHandler = nil
            connection.cancel()
            self.connect(to: Array(hosts.dropFirst()), port: port, sending: message)
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                guard !isConnected, !self.isClosed else { return }
                isConnected = true
                connection.send(content: message, completion: .contentProcessed { error in
                    if error != nil { self.close() }
                })
                self.relay(from: self.inbound, to: connection, endsSession: false)
                self.relay(from: connection, to: self.inbound, endsSession: true)
            case .waiting, .failed:
                // A refused connection reports .waiting.
                if isConnected { self.close() } else { tryNext() }
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.connectTimeout, execute: tryNext)
    }

    // MARK: - Relaying

    /// Passes bytes along until the source finishes. Waits for each chunk to be taken before reading
    /// more, so a slow side can't make Portify buffer without limit.
    private func relay(from source: NWConnection, to destination: NWConnection, endsSession: Bool) {
        source.receive(minimumIncompleteLength: 1, maximumLength: Self.chunkSize) { data, _, isComplete, error in
            guard !self.isClosed else { return }
            if error != nil { return self.close() }

            guard let data, !data.isEmpty else {
                if isComplete {
                    self.finish(destination, endsSession: endsSession)
                } else {
                    self.relay(from: source, to: destination, endsSession: endsSession)
                }
                return
            }
            destination.send(content: data, completion: .contentProcessed { error in
                guard !self.isClosed else { return }
                if error != nil {
                    self.close()
                } else if isComplete {
                    self.finish(destination, endsSession: endsSession)
                } else {
                    self.relay(from: source, to: destination, endsSession: endsSession)
                }
            })
        }
    }

    /// Tells the destination that no more data is coming. Sent on its own: attaching the last chunk
    /// to the final message can leave that chunk waiting forever.
    private func finish(_ destination: NWConnection, endsSession: Bool) {
        destination.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { error in
            if error != nil || endsSession { self.close() }
        })
    }

    // MARK: - Ending

    private func fail(_ status: Int, _ reason: String, body: String? = nil) {
        guard !isClosed else { return }
        let body = Data((body ?? reason).utf8)
        var response = Data("""
        HTTP/1.1 \(status) \(reason)\r
        Content-Type: text/plain; charset=utf-8\r
        Content-Length: \(body.count)\r
        Connection: close\r
        \r

        """.utf8)
        response.append(body)
        inbound.send(content: response, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            self.close()
        })
    }

    private func close() {
        guard !isClosed else { return }
        isClosed = true
        for connection in [inbound, outbound].compactMap({ $0 }) {
            connection.stateUpdateHandler = nil
            connection.cancel()
        }
        outbound = nil
        onClose()
    }

    // MARK: - Headers

    /// Adds the X-Forwarded headers, and asks the server to close when done unless this is an upgrade.
    static func forwardedRequest(_ data: Data, request: HTTPRequestHead, host: String, isSecure: Bool = false) -> Data {
        guard let headEnd = data.firstRange(of: Data("\r\n\r\n".utf8)) else { return data }
        let isUpgrade = request.headers.contains { $0.name.lowercased() == "upgrade" }
        var replaced: Set<String> = ["x-forwarded-for", "x-forwarded-host", "x-forwarded-proto"]
        if !isUpgrade { replaced.formUnion(["connection", "keep-alive", "proxy-connection"]) }

        var lines = ["\(request.method) \(request.path) \(request.httpVersion)"]
        lines += request.headers
            .filter { !replaced.contains($0.name.lowercased()) }
            .map { "\($0.name): \($0.value)" }
        lines += ["X-Forwarded-For: 127.0.0.1", "X-Forwarded-Host: \(host)", "X-Forwarded-Proto: \(isSecure ? "https" : "http")"]
        if !isUpgrade { lines.append("Connection: close") }

        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8) + data[headEnd.upperBound...]
    }
}
