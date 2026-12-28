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

    private struct MutableState: Sendable {
        var state: ProxyState = .stopped
        var activeConnections: Int = 0
        var listenPort: UInt16
        var listener: NWListener?
    }

    private let _state: OSAllocatedUnfairLock<MutableState>
    private let router: ProxyRouter

    var state: ProxyState { _state.withLock { $0.state } }
    var activeConnections: Int { _state.withLock { $0.activeConnections } }

    init(router: ProxyRouter, port: UInt16 = 8080) {
        self.router = router
        self._state = OSAllocatedUnfairLock(initialState: MutableState(listenPort: port))
    }

    // MARK: - Lifecycle

    func start() async throws {
        let port = _state.withLock { s -> UInt16? in
            guard s.state != .running else { return nil }
            return s.listenPort
        }
        guard let listenPort = port else { return }

        await router.setProxyPort(listenPort)

        let parameters = ProxySession.tcpParameters
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host("127.0.0.1"),
            port: NWEndpoint.Port(rawValue: listenPort)!
        )
        parameters.acceptLocalOnly = true

        let newListener: NWListener
        do {
            newListener = try NWListener(using: parameters)
        } catch {
            _state.withLock { $0.state = .error("Failed to create listener: \(error.localizedDescription)") }
            throw error
        }

        newListener.newConnectionHandler = { [weak self] connection in
            guard let self else { return }
            self.handleIncomingConnection(connection)
        }

        _state.withLock { $0.listener = newListener }

        newListener.start(queue: .global(qos: .userInitiated))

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

            newListener.stateUpdateHandler = { [weak self] newState in
                guard let self else { return }
                switch newState {
                case .ready:
                    self._state.withLock { $0.state = .running }
                    resumeOnce(with: .success(()))
                case .failed(let error):
                    self._state.withLock { $0.state = .error(error.localizedDescription) }
                    resumeOnce(with: .failure(error))
                case .cancelled:
                    self._state.withLock { $0.state = .stopped }
                    resumeOnce(with: .failure(ProxyEngineError.cancelled))
                default:
                    break
                }
            }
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
    }

    func restart() async throws {
        stop()
        try await Task.sleep(for: .milliseconds(100))
        try await start()
    }

    func setPort(_ port: UInt16) {
        _state.withLock { $0.listenPort = port }
    }

    // MARK: - Connection Handling

    private func handleIncomingConnection(_ inbound: NWConnection) {
        _state.withLock { $0.activeConnections += 1 }
        ProxySession(inbound: inbound, router: router) { [weak self] in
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
