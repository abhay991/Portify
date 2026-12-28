import Foundation

struct AppSettings: Codable, Sendable, Hashable {
    enum Appearance: String, Codable, Sendable, CaseIterable, Hashable {
        case light
        case dark
        case system
    }

    var startAtLogin: Bool
    var autoStartProxy: Bool
    var defaultBrowser: String
    var defaultExtension: DomainExtension
    var defaultPort: Int
    var appearance: Appearance
    var portMonitoringEnabled: Bool
    /// Optional so settings saved before this existed still load.
    var customExtensions: [DomainExtension]?
    /// IDs of detected servers the user chose not to be offered.
    var hiddenServers: [String]?
    var mutedProjects: [UUID]?
    var notifyProjectStarted: Bool?
    var notifyServerFound: Bool?
    /// Nil until HTTPS is set up, which turns it on.
    var openWithHTTPS: Bool?

    var opensWithHTTPS: Bool {
        get { openWithHTTPS ?? false }
        set { openWithHTTPS = newValue }
    }

    /// Both kinds of notification are on until turned off.
    var notifiesProjectStarted: Bool {
        get { notifyProjectStarted ?? true }
        set { notifyProjectStarted = newValue }
    }

    var notifiesServerFound: Bool {
        get { notifyServerFound ?? true }
        set { notifyServerFound = newValue }
    }

    static let `default` = AppSettings(
        startAtLogin: false,
        autoStartProxy: true,
        defaultBrowser: "",
        defaultExtension: .localhost,
        defaultPort: 80,
        appearance: .system,
        portMonitoringEnabled: true
    )

    private static var settingsURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        let dir = appSupport.appendingPathComponent("Portify", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("settings.json")
    }

    static func load() -> AppSettings {
        guard let data = try? Data(contentsOf: settingsURL),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return .default
        }
        return settings
    }

    func save() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(self)
        try data.write(to: Self.settingsURL, options: .atomic)
    }
}
