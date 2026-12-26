import Foundation
import Network
import os

enum PortStatus: String, Sendable, Equatable {
    case running
    case stopped
    case unreachable
    case proxyError
}

struct PortStatusChange: Sendable {
    let port: Int
    let oldStatus: PortStatus
    let newStatus: PortStatus
}

actor PortMonitor {

    private var statuses: [Int: PortStatus] = [:]
    private var monitoringTask: Task<Void, Never>?
    private var continuations: [UUID: AsyncStream<PortStatusChange>.Continuation] = [:]
    private let minimumInterval: TimeInterval = 5

    // MARK: - Single Port Check

    func checkPort(_ port: Int) async -> PortStatus {
        guard (1...65535).contains(port) else { return .unreachable }

        // Some dev servers listen only on IPv6 loopback.
        var reachable = await tcpConnect(host: "127.0.0.1", port: port)
        if !reachable { reachable = await tcpConnect(host: "::1", port: port) }
        return reachable ? .running : .stopped
    }

    // MARK: - Batch Check

    func checkAllPorts(_ ports: [Int]) async -> [Int: PortStatus] {
        await withTaskGroup(of: (Int, PortStatus).self, returning: [Int: PortStatus].self) { group in
            for port in ports {
                group.addTask {
                    let status = await self.checkPort(port)
                    return (port, status)
                }
            }
            var results: [Int: PortStatus] = [:]
            for await (port, status) in group {
                results[port] = status
            }
            return results
        }
    }

    // MARK: - Continuous Monitoring

    func startMonitoring(ports: [Int], interval: TimeInterval = 10) {
        stopMonitoring()
        let effectiveInterval = max(interval, minimumInterval)

        monitoringTask = Task { [weak self] in
            guard let self else { return }

            var currentStatuses = await self.checkAllPorts(ports)
            await self.updateStatuses(currentStatuses)

            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(effectiveInterval))
                guard !Task.isCancelled else { break }

                let newStatuses = await self.checkAllPorts(ports)
                for (port, newStatus) in newStatuses {
                    let oldStatus = currentStatuses[port] ?? .stopped
                    if oldStatus != newStatus {
                        await self.emitChange(PortStatusChange(
                            port: port,
                            oldStatus: oldStatus,
                            newStatus: newStatus
                        ))
                    }
                }
                currentStatuses = newStatuses
                await self.updateStatuses(newStatuses)
            }
        }
    }

    func stopMonitoring() {
        monitoringTask?.cancel()
        monitoringTask = nil
        for (_, continuation) in continuations {
            continuation.finish()
        }
        continuations.removeAll()
    }

    // MARK: - Status Stream

    func statusChanges() -> AsyncStream<PortStatusChange> {
        let id = UUID()
        return AsyncStream { continuation in
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                Task { await self.removeContinuation(id: id) }
            }
            self.continuations[id] = continuation
        }
    }

    func currentStatuses() -> [Int: PortStatus] {
        statuses
    }

    // MARK: - Process Detection (best effort)

    /// Attempts to find the process name listening on a given port.
    /// Uses `lsof` as a best-effort approach since direct proc_pidpath
    /// requires knowing the PID first, and there is no public API to
    /// map port -> PID without parsing system output.
    nonisolated func processName(for port: Int) async -> String? {
        guard (1...65535).contains(port) else { return nil }

        return await withCheckedContinuation { continuation in
            let pipe = Pipe()
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            process.arguments = ["-iTCP:\(port)", "-sTCP:LISTEN", "-t"]
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice

            do {
                try process.run()
                process.waitUntilExit()

                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                guard let output = String(data: data, encoding: .utf8),
                      !output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continuation.resume(returning: nil)
                    return
                }

                let pidString = output.trimmingCharacters(in: .whitespacesAndNewlines)
                    .components(separatedBy: "\n")
                    .first ?? ""
                guard let pid = Int32(pidString) else {
                    continuation.resume(returning: nil)
                    return
                }

                let pathBuffer = UnsafeMutablePointer<CChar>.allocate(capacity: Int(MAXPATHLEN))
                defer { pathBuffer.deallocate() }
                let len = proc_pidpath(pid, pathBuffer, UInt32(MAXPATHLEN))
                if len > 0 {
                    let fullPath = String(cString: pathBuffer)
                    let name = (fullPath as NSString).lastPathComponent
                    continuation.resume(returning: name)
                } else {
                    continuation.resume(returning: "PID \(pid)")
                }
            } catch {
                continuation.resume(returning: nil)
            }
        }
    }

    // MARK: - Private

    private func updateStatuses(_ newStatuses: [Int: PortStatus]) {
        statuses = newStatuses
    }

    private func emitChange(_ change: PortStatusChange) {
        for (_, continuation) in continuations {
            continuation.yield(change)
        }
    }

    private func removeContinuation(id: UUID) {
        continuations.removeValue(forKey: id)
    }

    private nonisolated func tcpConnect(host: String, port: Int) async -> Bool {
        await withCheckedContinuation { continuation in
            let endpoint = NWEndpoint.hostPort(
                host: NWEndpoint.Host(host),
                port: NWEndpoint.Port(rawValue: UInt16(port))!
            )
            let connection = NWConnection(to: endpoint, using: .tcp)

            let resumed = OSAllocatedUnfairLock(initialState: false)
            @Sendable func finish(_ reachable: Bool) {
                let isFirst = resumed.withLock { done -> Bool in
                    defer { done = true }
                    return !done
                }
                guard isFirst else { return }
                connection.cancel()
                continuation.resume(returning: reachable)
            }

            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(true)
                case .waiting, .failed, .cancelled:
                    // A refused connection reports .waiting, not .failed.
                    finish(false)
                default:
                    break
                }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) { finish(false) }
            connection.start(queue: .global(qos: .utility))
        }
    }
}
