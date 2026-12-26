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
    private let connectionTimeout: TimeInterval = 30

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

        let parameters = NWParameters.tcp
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
        inbound.start(queue: .global(qos: .userInitiated))
        receiveRequest(from: inbound)
    }

    private func receiveRequest(from inbound: NWConnection) {
        inbound.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            guard let self else {
                inbound.cancel()
                return
            }

            if error != nil {
                self.closeConnection(inbound)
                return
            }

            guard let data = content, !data.isEmpty else {
                if isComplete {
                    self.closeConnection(inbound)
                }
                return
            }

            self.processRequest(data: data, inbound: inbound)
        }
    }

    private func processRequest(data: Data, inbound: NWConnection) {
        guard let request = HTTPRequestHead.parse(from: data) else {
            sendErrorResponse(to: inbound, status: 400, reason: "Bad Request")
            return
        }

        let currentState = _state.withLock { $0.state }

        if currentState != .running {
            sendErrorResponse(to: inbound, status: 503, reason: "Service Unavailable")
            return
        }

        guard let hostHeader = request.host else {
            sendErrorResponse(to: inbound, status: 400, reason: "Bad Request", body: "Missing Host header")
            return
        }

        Task { [weak self] in
            guard let self else { return }
            guard let route = await self.router.lookupRoute(for: hostHeader) else {
                self.sendErrorResponse(to: inbound, status: 404, reason: "Not Found", body: "No route for host '\(hostHeader)'")
                return
            }

            let modifiedData = self.injectForwardingHeaders(
                requestData: data,
                request: request,
                forwardedHost: hostHeader
            )

            self.forwardToDestination(
                data: modifiedData,
                route: route,
                inbound: inbound
            )
        }
    }

    private func forwardToDestination(data: Data, route: ProxyRoute, inbound: NWConnection) {
        let endpoint = NWEndpoint.hostPort(
            host: NWEndpoint.Host(route.host),
            port: NWEndpoint.Port(rawValue: route.port)!
        )

        let outbound = NWConnection(to: endpoint, using: .tcp)

        let timeout = DispatchWorkItem { [weak self] in
            outbound.cancel()
            self?.sendErrorResponse(to: inbound, status: 504, reason: "Gateway Timeout")
        }
        DispatchQueue.global().asyncAfter(
            deadline: .now() + connectionTimeout,
            execute: timeout
        )

        nonisolated(unsafe) let capturedTimeout = timeout

        outbound.stateUpdateHandler = { [weak self] newState in
            switch newState {
            case .ready:
                capturedTimeout.cancel()
                outbound.send(content: data, completion: .contentProcessed { [weak self] error in
                    if let error {
                        self?.sendErrorResponse(to: inbound, status: 502, reason: "Bad Gateway", body: error.localizedDescription)
                        outbound.cancel()
                        return
                    }
                    self?.relayResponse(from: outbound, to: inbound)
                })
            case .failed:
                capturedTimeout.cancel()
                self?.sendErrorResponse(to: inbound, status: 502, reason: "Bad Gateway")
                outbound.cancel()
            case .cancelled:
                capturedTimeout.cancel()
            default:
                break
            }
        }

        outbound.start(queue: .global(qos: .userInitiated))
    }

    private func relayResponse(from outbound: NWConnection, to inbound: NWConnection) {
        outbound.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] content, _, isComplete, error in
            if let data = content, !data.isEmpty {
                inbound.send(content: data, completion: .contentProcessed { [weak self] sendError in
                    if sendError != nil {
                        outbound.cancel()
                        self?.closeConnection(inbound)
                        return
                    }
                    if isComplete {
                        outbound.cancel()
                        self?.closeConnection(inbound)
                    } else {
                        self?.relayResponse(from: outbound, to: inbound)
                    }
                })
            } else if isComplete || error != nil {
                outbound.cancel()
                self?.closeConnection(inbound)
            }
        }
    }

    // MARK: - HTTP Helpers

    private func injectForwardingHeaders(requestData: Data, request: HTTPRequestHead, forwardedHost: String) -> Data {
        guard let headerEnd = requestData.firstRange(of: Data("\r\n\r\n".utf8)) else {
            return requestData
        }

        let headPortion = requestData[requestData.startIndex..<headerEnd.lowerBound]
        let bodyPortion = requestData[headerEnd.upperBound...]

        guard var headerString = String(data: Data(headPortion), encoding: .utf8) else {
            return requestData
        }

        let forwardingHeaders = [
            "X-Forwarded-For: 127.0.0.1",
            "X-Forwarded-Host: \(forwardedHost)",
            "X-Forwarded-Proto: http"
        ]

        for header in forwardingHeaders {
            headerString += "\r\n\(header)"
        }

        var result = Data(headerString.utf8)
        result.append(Data("\r\n\r\n".utf8))
        result.append(contentsOf: bodyPortion)
        return result
    }

    private func sendErrorResponse(to connection: NWConnection, status: Int, reason: String, body: String? = nil) {
        let responseBody = body ?? reason
        let bodyData = Data(responseBody.utf8)
        let response = "HTTP/1.1 \(status) \(reason)\r\nContent-Type: text/plain\r\nContent-Length: \(bodyData.count)\r\nConnection: close\r\n\r\n"
        var data = Data(response.utf8)
        data.append(bodyData)

        connection.send(content: data, completion: .contentProcessed { [weak self] _ in
            self?.closeConnection(connection)
        })
    }

    private func closeConnection(_ connection: NWConnection) {
        connection.cancel()
        _state.withLock { $0.activeConnections = max(0, $0.activeConnections - 1) }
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
