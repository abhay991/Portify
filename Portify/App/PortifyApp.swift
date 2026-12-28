import SwiftUI

@main
struct PortifyApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var appState = AppState()

    var body: some Scene {
        Window("Portify", id: "main") {
            DashboardView()
                .environment(appState)
                .frame(minWidth: 720, minHeight: 480)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 900, height: 600)

        Settings {
            SettingsView()
                .environment(appState)
                .frame(width: 560, height: 620)
        }

        MenuBarExtra {
            MenuBarView()
                .environment(appState)
        } label: {
            MenuBarLabel()
                .environment(appState)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Always on screen, so it can reopen the main window when a notification asks for it.
private struct MenuBarLabel: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(nsImage: PortifyGlyph.image)
            .onChange(of: appState.serverToAdd) { _, server in
                guard server != nil else { return }
                openWindow(id: "main")
                SystemService.activateApp()
            }
    }
}

@Observable
@MainActor
final class AppState {
    var projects: [Project] = []
    var isProxyRunning = false
    var selectedProject: Project?
    var searchText = ""
    var settings: AppSettings = .load()
    var portStatuses: [Int: PortStatus] = [:]
    var isPortForwardingActive = false
    var isPortForwardingPersistent = false

    private(set) var httpsStatus = HTTPSStatus.off
    /// The endings this Mac's authority can vouch for. Empty until HTTPS is set up.
    private(set) var httpsEndings: [String] = []

    private let certificates = LocalCertificates()
    private var httpsRefresh: Task<Void, Never>?
    private var store: ProjectStore?
    private var router: ProxyRouter?
    private var proxyEngine: ProxyEngine?
    private var dnsServer: LocalDNSServer?
    private var portMonitor = PortMonitor()
    private let serverDetector = ServerDetector()
    private var detectedServers: [DetectedServer] = []
    /// Set when the user picks "Add Domain" in a notification.
    var serverToAdd: DetectedServer?

    private let notifications = NotificationService()
    private var startTracker = ServerStartTracker()
    /// Stops macOS from pausing the proxy and server checks while the window is closed.
    private let activity = ProcessInfo.processInfo.beginActivity(
        options: .userInitiatedAllowingIdleSystemSleep,
        reason: "Routing local domains"
    )

    init() {
        notifications.start { [weak self] in self?.handle($0) }
        Task {
            await self.bootstrap()
        }
    }

    private func bootstrap() async {
        SystemService.applyAppearance(settings.appearance)
        do {
            let s = try ProjectStore()
            self.store = s
            self.projects = try await s.getAll()

            let r = ProxyRouter()
            self.router = r
            let engine = ProxyEngine(router: r)
            self.proxyEngine = engine

            startDNSServer()

            if settings.autoStartProxy {
                do {
                    try await engine.start()
                    isProxyRunning = true
                    await syncRoutes()
                } catch {
                    print("Failed to start proxy: \(error)")
                }
            }

            refreshPortForwarding()
            await refreshHTTPS()
        } catch {
            print("Failed to initialize: \(error)")
        }
        Task { await notifications.requestPermission() }
        await monitorServers()
    }

    // MARK: - Monitoring

    private func monitorServers() async {
        while !Task.isCancelled {
            await refreshPortStatuses()
            await detectServers()
            notifyStartedServers()
            refreshPortForwarding()
            await refreshHTTPS()
            try? await Task.sleep(for: .seconds(5))
        }
    }

    private func notifyStartedServers() {
        let runningPorts = portStatuses.filter { $0.value == .running }.map(\.key)
        let started = startTracker.update(running: Set(runningPorts + detectedServers.map(\.port)))
        guard !started.isEmpty else { return }

        if settings.notifiesProjectStarted {
            for project in projects
            where project.isEnabled && started.contains(project.port) && !isMuted(project) {
                notifications.projectStarted(project, isProxyRunning: isProxyRunning)
            }
        }
        if settings.notifiesServerFound {
            for server in suggestedServers where started.contains(server.port) {
                notifications.serverFound(server)
            }
        }
    }

    private func handle(_ response: NotificationService.Response) {
        switch response {
        case .openProject(let id):
            guard let project = projects.first(where: { $0.id == id }) else { return }
            BrowserService.openURL(url(for: project))
        case .muteProject(let id):
            setMuted(true, projectID: id)
        case .addDomain(let server):
            serverToAdd = server
        case .hideServer(let server):
            hideServer(server)
        }
    }

    func isMuted(_ project: Project) -> Bool {
        settings.mutedProjects?.contains(project.id) == true
    }

    func setMuted(_ muted: Bool, projectID: UUID) {
        var ids = (settings.mutedProjects ?? []).filter { $0 != projectID }
        if muted { ids.append(projectID) }
        settings.mutedProjects = ids
        saveSettings()
    }

    private func startDNSServer() {
        do {
            let server = try LocalDNSServer()
            server.start()
            dnsServer = server
        } catch {
            print("Failed to start local DNS server: \(error)")
        }
    }

    func loadProjects() async {
        guard let store else { return }
        do {
            self.projects = try await store.getAll()
        } catch {
            print("Failed to load projects: \(error)")
        }
    }

    func addProject(_ project: Project) async throws {
        guard let store else { return }
        try await store.add(project)
        startTracker.markSeen(project.port)
        await loadProjects()
        await syncRoutes()
        await refreshHTTPS()
        await refreshPortStatuses()
    }

    func updateProject(_ project: Project) async throws {
        guard let store else { return }
        try await store.update(project)
        startTracker.markSeen(project.port)
        await loadProjects()
        await syncRoutes()
        await refreshHTTPS()
        await refreshPortStatuses()
    }

    func deleteProject(_ project: Project) async throws {
        guard let store else { return }
        try await store.delete(id: project.id)
        if selectedProject?.id == project.id {
            selectedProject = nil
        }
        await loadProjects()
        await syncRoutes()
        await refreshHTTPS()
        await refreshPortStatuses()
    }

    func toggleProject(_ project: Project) async throws {
        guard let store else { return }
        try await store.setEnabled(id: project.id, enabled: !project.isEnabled)
        await loadProjects()
        await syncRoutes()
        await refreshPortStatuses()
    }

    func isDomainTaken(_ domain: String, excluding id: UUID? = nil) async -> Bool {
        guard let store else { return false }
        return (try? await store.isDomainTaken(domain, excludingId: id)) ?? false
    }

    func toggleProxy() async {
        guard let engine = proxyEngine else { return }
        if isProxyRunning {
            engine.stop()
            isProxyRunning = false
        } else {
            do {
                try await engine.start()
                isProxyRunning = true
                await syncRoutes()
                refreshPortForwarding()
                await refreshHTTPS()
            } catch {
                print("Failed to start proxy: \(error)")
            }
        }
    }

    /// The check connects through port 80 to the proxy, so it only means something while the proxy runs.
    func refreshPortForwarding() {
        let isPersistent = SystemService.isPortForwardingPersistent()
        if isPersistent != isPortForwardingPersistent { isPortForwardingPersistent = isPersistent }
        guard isProxyRunning else { return }
        let isActive = SystemService.isPortForwardingActive()
        if isActive != isPortForwardingActive { isPortForwardingActive = isActive }
    }

    // MARK: - HTTPS

    enum HTTPSStatus: Equatable {
        case off
        case working
        /// Something else has to change first, and Portify keeps checking.
        case blocked(String)
        /// Setting up again fixes it.
        case broken(String)
    }

    func url(for project: Project) -> String { url(forDomain: project.domain) }

    /// Falls back to HTTP whenever HTTPS wouldn't load.
    func url(forDomain domain: String) -> String {
        let isSecure = settings.opensWithHTTPS && httpsStatus == .working
            && LocalCertificates.endings(httpsEndings, cover: domain)
        return Project.url(domain: domain, isSecure: isSecure)
    }

    /// Endings added after HTTPS was set up. The authority can't be widened, only replaced.
    var endingsWithoutHTTPS: [String] {
        guard !httpsEndings.isEmpty else { return [] }
        return usedEndings.filter { !LocalCertificates.endings(httpsEndings, cover: "a" + $0) }
    }

    private var usedEndings: [String] {
        let all = DomainExtension.builtIn + customExtensions + projects.compactMap { DomainExtension.matching($0.domain) }
        return Array(Set(all.map(\.rawValue))).sorted()
    }

    /// Keeps the certificate up to date, serves it, and checks the result. Never affects HTTP.
    /// Runs one at a time, so an older list of projects can't replace a newer one.
    func refreshHTTPS() async {
        let previous = httpsRefresh
        let task = Task {
            await previous?.value
            await performHTTPSRefresh()
        }
        httpsRefresh = task
        await task.value
    }

    private func performHTTPSRefresh() async {
        guard let engine = proxyEngine, isProxyRunning else { return }
        let authority = await certificates.authority()
        let endings = authority?.endings ?? []
        if endings != httpsEndings { httpsEndings = endings }

        var status = HTTPSStatus.off
        if authority == nil {
            engine.stopSecure()
        } else {
            status = await serveHTTPS(with: engine)
        }
        // The proxy may have been stopped while this was checking.
        guard isProxyRunning else { return engine.stopSecure() }
        if status != httpsStatus { httpsStatus = status }
    }

    private func serveHTTPS(with engine: ProxyEngine) async -> HTTPSStatus {
        let certificate: LocalCertificates.ServerCertificate
        do {
            certificate = try await certificates.serverCertificate(for: projects.map(\.domain))
        } catch {
            engine.stopSecure()
            return .broken("The certificate can't be used. Set it up again to replace it.")
        }
        do {
            try await engine.startSecure(with: certificate)
        } catch {
            return .blocked("Another app may be using port \(ProxyEngine.defaultSecurePort). HTTPS will start once it's free.")
        }

        if await CertificateTrust.check(port: 443) == .working { return .working }
        switch await CertificateTrust.check(port: ProxyEngine.defaultSecurePort) {
        case .working: return .blocked("Port 443 isn't reaching Portify. Check “Web addresses without a port” above.")
        case .untrusted: return .broken("Your Mac doesn't trust Portify's certificate. Set it up again to fix this.")
        case .unreachable: return .blocked("Portify's HTTPS connection isn't answering. It will keep trying.")
        }
    }

    /// Also used to approve new endings. Changes nothing if the user cancels the password prompt.
    func setUpHTTPS() async -> Bool {
        do {
            let authority = try await certificates.preparePendingAuthority(endings: usedEndings)
            guard await CertificateTrust.trust(authority) else {
                await certificates.discardPendingAuthority()
                return false
            }
            try await certificates.usePendingAuthority()
            // The old authority's key is already gone, so it's harmless if this is cancelled.
            _ = await CertificateTrust.removeTrust(except: authority)
            // Turn it on the first time only, so approving another ending keeps the user's choice.
            if settings.openWithHTTPS == nil {
                settings.opensWithHTTPS = true
                saveSettings()
            }
        } catch {
            print("Failed to set up HTTPS: \(error)")
            return false
        }
        await refreshHTTPS()
        return httpsStatus == .working
    }

    /// Keeps everything as it was if the user cancels the password prompt.
    func removeHTTPS() async -> Bool {
        guard await CertificateTrust.removeTrust() else { return false }
        do {
            try await certificates.removeAll()
        } catch {
            print("Failed to delete certificates: \(error)")
            return false
        }
        settings.openWithHTTPS = nil
        saveSettings()
        // Set here too, because refreshing does nothing while the proxy is off.
        httpsStatus = .off
        httpsEndings = []
        await refreshHTTPS()
        return true
    }

    // MARK: - Routes

    private func syncRoutes() async {
        guard let router else { return }
        let enabled = projects.filter(\.isEnabled)
        var routes: [String: ProxyRoute] = [:]
        for project in enabled {
            routes[project.domain] = ProxyRoute(host: project.host, port: UInt16(project.port))
        }
        try? await router.updateRoutes(routes)
    }

    var filteredProjects: [Project] {
        let list = searchText.isEmpty
            ? projects
            : projects.filter {
                $0.name.localizedCaseInsensitiveContains(searchText) ||
                $0.domain.localizedCaseInsensitiveContains(searchText)
            }
        return list.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    var runningProjects: [Project] {
        projects.filter { $0.isEnabled && portStatus(for: $0) == .running }
    }

    var stoppedProjects: [Project] {
        projects.filter { !$0.isEnabled || portStatus(for: $0) != .running }
    }

    func portStatus(for project: Project) -> PortStatus {
        portStatuses[project.port] ?? .stopped
    }

    func refreshPortStatuses() async {
        let ports = Array(Set(projects.map(\.port)))
        guard !ports.isEmpty else {
            portStatuses = [:]
            return
        }
        portStatuses = await portMonitor.checkAllPorts(ports)
    }

    // MARK: - Detected Servers

    private var newServers: [DetectedServer] {
        let usedPorts = Set(projects.map(\.port))
        return detectedServers.filter { !usedPorts.contains($0.port) }
    }

    var suggestedServers: [DetectedServer] {
        let hidden = Set(settings.hiddenServers ?? [])
        return newServers.filter { !hidden.contains($0.id) }
    }

    var hiddenServerCount: Int { newServers.count - suggestedServers.count }

    func detectServers() async {
        let servers = await serverDetector.scan()
        if servers != detectedServers { detectedServers = servers }
    }

    func hideServer(_ server: DetectedServer) {
        guard settings.hiddenServers?.contains(server.id) != true else { return }
        settings.hiddenServers = (settings.hiddenServers ?? []) + [server.id]
        saveSettings()
    }

    func showHiddenServers() {
        settings.hiddenServers = nil
        saveSettings()
    }

    // MARK: - Domain Endings

    var customExtensions: [DomainExtension] { settings.customExtensions ?? [] }

    func addCustomExtension(_ domainExtension: DomainExtension) {
        guard !domainExtension.isBuiltIn, !customExtensions.contains(domainExtension) else { return }
        settings.customExtensions = customExtensions + [domainExtension]
        saveSettings()
    }

    func projectCount(using domainExtension: DomainExtension) -> Int {
        projects.filter { DomainExtension.matching($0.domain) == domainExtension }.count
    }

    /// Also removes the ending's resolver file. Keeps the ending if that is cancelled or fails.
    func removeCustomExtension(_ domainExtension: DomainExtension) async -> Bool {
        guard projectCount(using: domainExtension) == 0 else { return false }
        if SystemService.isResolverConfigured(for: domainExtension) {
            guard await SystemService.removeResolver(for: domainExtension) else { return false }
        }
        settings.customExtensions = customExtensions.filter { $0 != domainExtension }
        if settings.defaultExtension == domainExtension {
            settings.defaultExtension = .localhost
        }
        saveSettings()
        return true
    }

    func saveSettings() {
        try? settings.save()
    }

}
