import Foundation
import Network
import os

/// A web server running from a project folder on this Mac that isn't in Portify yet.
struct DetectedServer: Identifiable, Hashable, Sendable {
    let port: Int
    let host: String
    let folder: String

    var id: String { "\(port):\(folder)" }

    /// The folder name, plus its parent for generic names: `Shop App/mobile` gives "Shop App Mobile".
    var suggestedName: String {
        let generic: Set<String> = [
            "api", "app", "backend", "client", "frontend", "mobile", "server", "site", "src", "ui", "web", "website",
        ]
        let url = URL(fileURLWithPath: folder)
        let name = url.lastPathComponent
        guard generic.contains(name.lowercased()) else { return name }
        return "\(url.deletingLastPathComponent().lastPathComponent) \(name == name.lowercased() ? name.capitalized : name)"
    }

    var suggestedDomainPrefix: String {
        suggestedName.lowercased()
            .split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
            .joined(separator: "-")
    }

    var displayFolder: String { (folder as NSString).abbreviatingWithTildeInPath }
}

/// Finds dev servers: this user's listening processes, started in a folder inside the
/// home folder, that answer HTTP.
actor ServerDetector {
    struct Listener: Hashable, Sendable {
        let pid: Int
        let command: String
        let port: Int
        let host: String
    }

    private struct Probe {
        var isWebServer = false
        var attempts = 0
    }

    private static let ignoredCommands: Set<String> = ["Portify", "adb", "claude", "ssh"]
    private static let maxProbeAttempts = 3

    /// Remembered so each server is asked only until it answers, or a few times at most.
    private var probes: [Listener: Probe] = [:]

    func scan() async -> [DetectedServer] {
        let listeners = Self.parseListeners(
            await Self.lsof(["-nP", "-a", "-u", String(getuid()), "-iTCP", "-sTCP:LISTEN", "-Fpcn"])
        ).filter { !Self.ignoredCommands.contains($0.command) }
        guard !listeners.isEmpty else { return [] }

        let pids = Set(listeners.map(\.pid)).map(String.init).joined(separator: ",")
        let folders = Self.parseFolders(await Self.lsof(["-nP", "-a", "-p", pids, "-d", "cwd", "-Fpn"]))
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = listeners.compactMap { listener -> (Listener, String)? in
            guard let folder = folders[listener.pid], Self.isProjectFolder(folder, home: home) else { return nil }
            return (listener, folder)
        }

        let current = Set(candidates.map(\.0))
        probes = probes.filter { current.contains($0.key) }
        await withTaskGroup(of: (Listener, Bool).self) { group in
            for (listener, _) in candidates {
                let probe = probes[listener, default: Probe()]
                guard !probe.isWebServer, probe.attempts < Self.maxProbeAttempts else { continue }
                group.addTask { (listener, await Self.answersHTTP(host: listener.host, port: listener.port)) }
            }
            for await (listener, answered) in group {
                probes[listener, default: Probe()].isWebServer = answered
                probes[listener, default: Probe()].attempts += 1
            }
        }

        return candidates
            .filter { probes[$0.0]?.isWebServer == true }
            .map { DetectedServer(port: $0.0.port, host: $0.0.host, folder: $0.1) }
            .sorted { $0.port < $1.port }
    }

    // MARK: - Parsing

    /// Parses `lsof -Fpcn`. Skips the temporary ports macOS hands out, which dev servers rarely use.
    static func parseListeners(_ output: String) -> [Listener] {
        var pid = 0
        var command = ""
        var found: [Int: Listener] = [:]
        for line in output.split(separator: "\n") {
            let value = line.dropFirst()
            switch line.first {
            case "p":
                pid = Int(value) ?? 0
            case "c":
                command = String(value)
            case "n":
                guard let colon = value.lastIndex(of: ":"),
                      let port = Int(value[value.index(after: colon)...]),
                      (1..<49152).contains(port) else { continue }
                let address = value[..<colon]
                let host: String
                switch address {
                case "*", "127.0.0.1", "[::]": host = "127.0.0.1"
                case "[::1]": host = "::1"
                default: continue
                }
                // Prefer IPv4 when a server listens on both.
                if found[port] == nil || host == "127.0.0.1" {
                    found[port] = Listener(pid: pid, command: command, port: port, host: host)
                }
            default:
                continue
            }
        }
        return found.values.sorted { $0.port < $1.port }
    }

    static func parseFolders(_ output: String) -> [Int: String] {
        var pid = 0
        var folders: [Int: String] = [:]
        for line in output.split(separator: "\n") {
            if line.first == "p" { pid = Int(line.dropFirst()) ?? 0 }
            if line.first == "n" { folders[pid] = String(line.dropFirst()) }
        }
        return folders
    }

    /// Inside the home folder, but not the home folder itself, Library or hidden folders.
    static func isProjectFolder(_ folder: String, home: String) -> Bool {
        guard folder.hasPrefix(home + "/") else { return false }
        let first = folder.dropFirst(home.count + 1).split(separator: "/").first ?? ""
        return !first.isEmpty && first != "Library" && !first.hasPrefix(".")
    }

    // MARK: - System

    private static func lsof(_ arguments: [String]) async -> String {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                let pipe = Pipe()
                process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
                process.arguments = arguments
                process.standardOutput = pipe
                process.standardError = FileHandle.nullDevice
                do {
                    try process.run()
                } catch {
                    continuation.resume(returning: "")
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                continuation.resume(returning: String(decoding: data, as: UTF8.self))
            }
        }
    }

    static func answersHTTP(host: String, port: Int) async -> Bool {
        await withCheckedContinuation { continuation in
            let connection = NWConnection(
                host: NWEndpoint.Host(host),
                port: NWEndpoint.Port(rawValue: UInt16(port))!,
                using: .tcp
            )
            let resumed = OSAllocatedUnfairLock(initialState: false)
            @Sendable func finish(_ result: Bool) {
                let isFirst = resumed.withLock { done -> Bool in
                    defer { done = true }
                    return !done
                }
                guard isFirst else { return }
                connection.cancel()
                continuation.resume(returning: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    // Any HTTP reply counts. OPTIONS avoids making dev servers build a page, as GET or HEAD can.
                    let request = "OPTIONS / HTTP/1.1\r\nHost: localhost:\(port)\r\nConnection: close\r\n\r\n"
                    connection.send(content: Data(request.utf8), completion: .contentProcessed { _ in })
                    connection.receive(minimumIncompleteLength: 5, maximumLength: 1024) { data, _, _, _ in
                        finish(data?.starts(with: Data("HTTP/".utf8)) == true)
                    }
                case .waiting, .failed, .cancelled:
                    finish(false)
                default:
                    break
                }
            }
            connection.start(queue: .global(qos: .utility))
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { finish(false) }
        }
    }
}
