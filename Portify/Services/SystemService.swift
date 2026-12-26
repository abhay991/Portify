import AppKit
import ServiceManagement

enum SystemService {
    // MARK: - Appearance

    @MainActor
    static func applyAppearance(_ appearance: AppSettings.Appearance) {
        NSApplication.shared.appearance = switch appearance {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    // MARK: - Launch at Login

    /// macOS can only register a login item for a packaged .app, not a bare `swift run` binary.
    static var canLaunchAtLogin: Bool {
        Bundle.main.bundleURL.pathExtension == "app"
    }

    static func isLaunchAtLoginEnabled() -> Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setLaunchAtLogin(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    // MARK: - Port Forwarding

    /// Checks that port 80 actually accepts connections, not just that the config files exist:
    /// pf can reject the config, or be disabled after a reboot. The proxy must be running.
    static func isPortForwardingActive() -> Bool {
        guard FileManager.default.fileExists(atPath: PortForwardingScripts.anchorPath) else { return false }

        let fd = socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = UInt16(80).bigEndian
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
    }

    /// Whether forwarding is also set to come back after a restart.
    static func isPortForwardingPersistent() -> Bool {
        FileManager.default.fileExists(atPath: PortForwardingScripts.daemonPath)
    }

    static func setupPortForwarding() async -> Bool {
        await runAsAdministrator(PortForwardingScripts.install)
    }

    static func removePortForwarding() async -> Bool {
        await runAsAdministrator(PortForwardingScripts.remove)
    }

    // MARK: - Domain Resolver

    private static let resolverMarker = "# Added by Portify"

    static func isResolverConfigured(for domainExtension: DomainExtension) -> Bool {
        guard let content = try? String(contentsOfFile: domainExtension.resolverPath, encoding: .utf8) else {
            return false
        }
        return content.contains(resolverMarker) && content.contains("port \(LocalDNSServer.port)")
    }

    /// Tells macOS to look up this ending with Portify. Never replaces another tool's file.
    static func setupResolver(for domainExtension: DomainExtension) async -> Bool {
        let path = domainExtension.resolverPath
        return await runAsAdministrator("""
        #!/bin/bash
        set -e
        if [ -e '\(path)' ] && ! grep -q '\(resolverMarker)' '\(path)'; then
            exit 1
        fi
        mkdir -p /etc/resolver
        cat > '\(path)' << 'RESOLVER'
        \(resolverMarker)
        nameserver 127.0.0.1
        port \(LocalDNSServer.port)
        RESOLVER
        chmod 644 '\(path)'
        dscacheutil -flushcache
        killall -HUP mDNSResponder || true
        """)
    }

    /// Deletes the resolver file, but only if Portify created it.
    static func removeResolver(for domainExtension: DomainExtension) async -> Bool {
        let path = domainExtension.resolverPath
        return await runAsAdministrator("""
        #!/bin/bash
        set -e
        grep -q '\(resolverMarker)' '\(path)'
        rm -f '\(path)'
        dscacheutil -flushcache
        killall -HUP mDNSResponder || true
        """)
    }

    // MARK: - Administrator Scripts

    private static func runAsAdministrator(_ script: String) async -> Bool {
        let scriptPath = FileManager.default.temporaryDirectory
            .appendingPathComponent("portify-\(UUID().uuidString).sh")
        try? script.write(to: scriptPath, atomically: true, encoding: .utf8)
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptPath.path)

        let escapedPath = scriptPath.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escapedPath)\" with administrator privileges"

        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", appleScript]
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice

                do {
                    try process.run()
                    process.waitUntilExit()
                    try? FileManager.default.removeItem(at: scriptPath)
                    continuation.resume(returning: process.terminationStatus == 0)
                } catch {
                    try? FileManager.default.removeItem(at: scriptPath)
                    continuation.resume(returning: false)
                }
            }
        }
    }

    // MARK: - Window Management

    static func activateApp() {
        NSApplication.shared.activate(ignoringOtherApps: true)
    }

    static func bringWindowToFront() {
        activateApp()
        if let window = NSApplication.shared.windows.first(where: { $0.canBecomeMain }) {
            window.makeKeyAndOrderFront(nil)
        }
    }
}
