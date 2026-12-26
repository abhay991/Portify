import AppKit
import UserNotifications

/// Sends "server started" notifications and reports which button was clicked.
@MainActor
final class NotificationService: NSObject {
    enum Response {
        case openProject(UUID)
        case muteProject(UUID)
        case addDomain(DetectedServer)
        case hideServer(DetectedServer)
    }

    enum Permission {
        case unavailable, notAsked, allowed, denied
    }

    /// macOS only delivers notifications for a packaged .app; asking from a bare binary crashes.
    static var isAvailable: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    private enum ID {
        static let project = "project-started"
        static let server = "server-found"
        static let open = "open"
        static let mute = "mute"
        static let addDomain = "add-domain"
        static let hide = "hide"
    }

    private var onResponse: (Response) -> Void = { _ in }

    /// Call while the app is launching, so a click that opened Portify isn't missed.
    func start(onResponse: @escaping (Response) -> Void) {
        self.onResponse = onResponse
        guard Self.isAvailable else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: ID.project,
                actions: [
                    UNNotificationAction(identifier: ID.open, title: "Open in Browser"),
                    UNNotificationAction(identifier: ID.mute, title: "Don't Show for This Project"),
                ],
                intentIdentifiers: []
            ),
            UNNotificationCategory(
                identifier: ID.server,
                actions: [
                    UNNotificationAction(identifier: ID.addDomain, title: "Add Domain…", options: .foreground),
                    UNNotificationAction(identifier: ID.hide, title: "Don't Ask About This Server"),
                ],
                intentIdentifiers: []
            ),
        ])
    }

    func requestPermission() async {
        guard Self.isAvailable else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    }

    static func permission() async -> Permission {
        guard isAvailable else { return .unavailable }
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: return .notAsked
        case .denied: return .denied
        default: return .allowed
        }
    }

    static func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") {
            NSWorkspace.shared.open(url)
        }
    }

    // MARK: - Sending

    func projectStarted(_ project: Project, isProxyRunning: Bool) {
        send(
            id: "project-\(project.id)",
            category: ID.project,
            title: "\(project.name) is running",
            body: isProxyRunning
                ? "Open it at \(project.domain)"
                : "Start the Portify proxy to use \(project.domain)",
            info: ["project": project.id.uuidString]
        )
    }

    func serverFound(_ server: DetectedServer) {
        send(
            id: "server-\(server.id)",
            category: ID.server,
            title: "\(server.suggestedName) started on port \(server.port)",
            body: "Give it a domain so you don't need the port?",
            info: ["port": server.port, "host": server.host, "folder": server.folder]
        )
    }

    private func send(id: String, category: String, title: String, body: String, info: [String: Any]) {
        guard Self.isAvailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = category
        content.userInfo = info
        // Reusing the identifier replaces an older notification about the same server.
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
    }

    // MARK: - Responses

    nonisolated static func response(action: String, info: [AnyHashable: Any]) -> Response? {
        if let id = (info["project"] as? String).flatMap(UUID.init(uuidString:)) {
            switch action {
            case ID.open, UNNotificationDefaultActionIdentifier: return .openProject(id)
            case ID.mute: return .muteProject(id)
            default: return nil
            }
        }
        if let port = info["port"] as? Int, let host = info["host"] as? String, let folder = info["folder"] as? String {
            let server = DetectedServer(port: port, host: host, folder: folder)
            switch action {
            case ID.addDomain, UNNotificationDefaultActionIdentifier: return .addDomain(server)
            case ID.hide: return .hideServer(server)
            default: return nil
            }
        }
        return nil
    }
}

extension NotificationService: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard let parsed = Self.response(
            action: response.actionIdentifier,
            info: response.notification.request.content.userInfo
        ) else { return }
        await MainActor.run { onResponse(parsed) }
    }
}
