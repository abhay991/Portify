@preconcurrency import Foundation
import Network
import Observation
import os

enum ProxyState: Sendable, Equatable {
    case stopped
    case running
    case error(String)
}

@Observable
final class ProxyEngine: @unchecked Sendable {

    static let defaultSecurePort: UInt16 = 8443

    private struct MutableState: Sendable {
        var state: ProxyState = .stopped
        var activeConnections: Int = 0
        var listenPort: UInt16
        var listener: NWListener?
        var securePort: UInt16
        var secureListener: NWListener?
        var secureCertificateID: UUID?
    }

    private let _state: OSAllocatedUnfairLock<MutableState>
    private let router: ProxyRouter

    var state: ProxyState { _state.withLock { $0.state } }
    var activeConnections: Int { _state.withLock { $0.activeConnections } }

    init(router: ProxyRouter, port: UInt16 = 8080, securePort: UInt16 = ProxyEngine.defaultSecurePort) {
        self.router = router
        self._state = OSAllocatedUnfairLock(initialState: MutableState(listenPort: port, securePort: securePort))
    }

    // MARK: - Lifecycle

    func start() async throws {
        let port = _state.withLock { s -> UInt16? in
            guard s.state != .running else { return nil }
            return s.listenPort
        }
        guard let listenPort = port else { return }

        await router.setProxyPort(listenPort)

        do {
            _ = try await startListener(port: listenPort, tls: nil) { [weak self] listener, newState in
                self?._state.withLock { s in
                    // A cancelled listener reports late, when another one may have taken over.
                    if let current = s.listener, current !== listener { return }
                    switch newState {
                    case .ready:
                        s.listener = listener
                        s.state = .running
                    case .failed(let error):
                        s.listener = nil
                        s.state = .error(error.localizedDescription)
                    case .cancelled:
                        s.listener = nil
                        s.state = .stopped
                    default: break
                    }
                }
            }
        } catch {
            _state.withLock { $0.state = .error(error.localizedDescription) }
            throw error
        }
    }

    func stop() {
        let currentListener = _state.withLock { s -> NWListener? in
            let l = s.listener
            s.listener = nil
            s.state = .stopped
            return l
        }
        currentListener?.cancel()
        stopSecure()
    }

    func restart() async throws {
        stop()
        try await Task.sleep(for: .milliseconds(100))
        try await start()
    }

    func setPort(_ port: UInt16) {
        _state.withLock { $0.listenPort = port }
    }

    // MARK: - HTTPS

    /// The certificate HTTPS is being served with, or nil while HTTPS is off.
    var secureCertificateID: UUID? { _state.withLock { $0.secureCertificateID } }

    /// Serves HTTPS with this certificate. If it was already on with another one, only new
    /// connections use the new certificate: open ones, such as live reload, carry on.
    func startSecure(with certificate: LocalCertificates.ServerCertificate) async throws {
        guard secureCertificateID != certificate.id else { return }
        guard let identity = sec_identity_create(certificate.identity) else {
            throw ProxyEngineError.bindFailed("The certificate can't be used")
        }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, identity)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        sec_protocol_options_add_tls_application_protocol(tls.securityProtocolOptions, "http/1.1")

        let isReplacing = secureCertificateID != nil
        stopSecure()
        let port = _state.withLock { $0.securePort }
        for attempt in 1... {
            do {
                _ = try await startListener(port: port, tls: tls) { [weak self] listener, newState in
                    self?._state.withLock { s in
                        if let current = s.secureListener, current !== listener { return }
                        switch newState {
                        case .ready:
                            s.secureListener = listener
                            s.secureCertificateID = certificate.id
                        case .failed, .cancelled:
                            s.secureListener = nil
                            s.secureCertificateID = nil
                        default: break
                        }
                    }
                }
                return
            } catch where isReplacing && attempt < 20 {
                // The old listener needs a moment to let go of the port.
                try await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    func stopSecure() {
        let listener = _state.withLock { s -> NWListener? in
            let l = s.secureListener
            s.secureListener = nil
            s.secureCertificateID = nil
            return l
        }
        listener?.cancel()
    }

    // MARK: - Listening

    /// Returns once the listener is ready, and throws if it can't start.
    private func startListener(
        port: UInt16,
        tls: NWProtocolTLS.Options?,
        onState: @escaping @Sendable (NWListener, NWListener.State) -> Void
    ) async throws -> NWListener {
        let parameters = ProxySession.tcpParameters(tls: tls)
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: NWEndpoint.Port(rawValue: port)!
        )
        parameters.acceptLocalOnly = true

        let listener = try NWListener(using: parameters)
        let isSecure = tls != nil
        listener.newConnectionHandler = { [weak self] connection in
            self?.handleIncomingConnection(connection, isSecure: isSecure)
        }

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            let resumed = OSAllocatedUnfairLock(initialState: false)

            @Sendable func resumeOnce(with result: Result<Void, Error>) {
                let shouldResume = resumed.withLock { r -> Bool in
                    guard !r else { return false }
                    r = true
                    return true
                }
                if shouldResume {
                    continuation.resume(with: result)
                }
            }

            listener.stateUpdateHandler = { [weak listener] newState in
                guard let listener else { return }
                onState(listener, newState)
                switch newState {
                case .ready:
                    resumeOnce(with: .success(()))
                case .failed(let error), .waiting(let error):
                    listener.cancel()
                    resumeOnce(with: .failure(error))
                case .cancelled:
                    resumeOnce(with: .failure(ProxyEngineError.cancelled))
                default:
                    break
                }
            }
            listener.start(queue: .global(qos: .userInitiated))
        }
        return listener
    }

    // MARK: - Connection Handling

    private func handleIncomingConnection(_ inbound: NWConnection, isSecure: Bool) {
        _state.withLock { $0.activeConnections += 1 }
        ProxySession(inbound: inbound, router: router, isSecure: isSecure) { [weak self] in
            self?._state.withLock { $0.activeConnections -= 1 }
        }.start()
    }
}

// MARK: - HTTP Request Parser

struct HTTPRequestHead: Sendable {
    let method: String
    let path: String
    let httpVersion: String
    let headers: [(name: String, value: String)]

    var host: String? {
        headers.first(where: { $0.name.lowercased() == "host" })?.value
    }

    static func parse(from data: Data) -> HTTPRequestHead? {
        guard let headerEnd = data.firstRange(of: Data("\r\n\r\n".utf8)) else {
            return nil
        }

        let headData = data[data.startIndex..<headerEnd.lowerBound]
        guard let headString = String(data: Data(headData), encoding: .utf8) else {
            return nil
        }

        let lines = headString.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }

        let parts = requestLine.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2 else { return nil }

        let method = String(parts[0])
        let path = String(parts[1])
        let version = parts.count > 2 ? String(parts[2]) : "HTTP/1.1"

        let validMethods: Set<String> = ["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS", "HEAD", "CONNECT", "TRACE"]
        guard validMethods.contains(method) else { return nil }

        var headers: [(name: String, value: String)] = []
        for line in lines.dropFirst() {
            guard let colonIndex = line.firstIndex(of: ":") else { continue }
            let name = String(line[line.startIndex..<colonIndex]).trimmingCharacters(in: .whitespaces)
            let value = String(line[line.index(after: colonIndex)...]).trimmingCharacters(in: .whitespaces)
            if !name.isEmpty {
                headers.append((name: name, value: value))
            }
        }

        return HTTPRequestHead(method: method, path: path, httpVersion: version, headers: headers)
    }
}

enum ProxyEngineError: Error, LocalizedError, Sendable {
    case cancelled
    case bindFailed(String)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            "Proxy was cancelled"
        case .bindFailed(let reason):
            "Failed to bind: \(reason)"
        }
    }
}
