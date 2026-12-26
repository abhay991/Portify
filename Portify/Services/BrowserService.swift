import AppKit
import CoreServices

enum BrowserService {
    static func openURL(_ urlString: String) {
        guard let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    static func openURL(_ urlString: String, inBrowser bundleID: String) {
        guard let url = URL(string: urlString) else { return }
        let config = NSWorkspace.OpenConfiguration()
        guard let browserURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            openURL(urlString)
            return
        }
        NSWorkspace.shared.open([url], withApplicationAt: browserURL, configuration: config)
    }

    static func copyURL(_ urlString: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(urlString, forType: .string)
    }

    struct BrowserInfo: Sendable {
        let name: String
        let bundleID: String
    }

    static func installedBrowsers() -> [BrowserInfo] {
        let httpURL = URL(string: "http://example.com")!
        guard let appURLs = LSCopyApplicationURLsForURL(httpURL as CFURL, .all)?.takeRetainedValue() as? [URL] else {
            return []
        }

        var seen = Set<String>()
        var browsers: [BrowserInfo] = []

        for appURL in appURLs {
            guard let bundle = Bundle(url: appURL),
                  let bundleID = bundle.bundleIdentifier,
                  let name = bundle.infoDictionary?["CFBundleName"] as? String ?? bundle.infoDictionary?["CFBundleDisplayName"] as? String else {
                continue
            }
            let key = bundleID.lowercased()
            guard !seen.contains(key) else { continue }
            seen.insert(key)
            browsers.append(BrowserInfo(name: name, bundleID: bundleID))
        }

        return browsers.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }

    static func defaultBrowser() -> BrowserInfo? {
        guard let appURL = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "http://example.com")!) else {
            return nil
        }
        guard let bundle = Bundle(url: appURL),
              let bundleID = bundle.bundleIdentifier else {
            return nil
        }
        let name = bundle.infoDictionary?["CFBundleName"] as? String
            ?? bundle.infoDictionary?["CFBundleDisplayName"] as? String
            ?? bundleID
        return BrowserInfo(name: name, bundleID: bundleID)
    }
}
