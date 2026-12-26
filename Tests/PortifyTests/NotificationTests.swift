import UserNotifications
import XCTest
@testable import Portify

final class NotificationTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 0)
    private func after(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    func testServersAlreadyRunningAtLaunchAreNotAnnounced() {
        var tracker = ServerStartTracker()
        XCTAssertEqual(tracker.update(running: [3000], at: start), [])
        XCTAssertEqual(tracker.update(running: [3000, 5173], at: after(5)), [5173])
        XCTAssertEqual(tracker.update(running: [3000, 5173], at: after(10)), [])
    }

    func testQuickRestartIsIgnoredButLaterStartIsAnnounced() {
        var tracker = ServerStartTracker()
        _ = tracker.update(running: [3000], at: start)
        _ = tracker.update(running: [], at: after(5))
        XCTAssertEqual(tracker.update(running: [3000], at: after(10)), [])
        _ = tracker.update(running: [], at: after(15))
        XCTAssertEqual(tracker.update(running: [3000], at: after(60)), [3000])
    }

    func testAddedProjectIsNotAnnounced() {
        var tracker = ServerStartTracker()
        _ = tracker.update(running: [], at: start)
        tracker.markSeen(4000, at: after(4))
        XCTAssertEqual(tracker.update(running: [4000], at: after(5)), [])
    }

    func testNotificationButtons() {
        let id = UUID()
        let project = ["project": id.uuidString]
        guard case .openProject(id) = NotificationService.response(action: UNNotificationDefaultActionIdentifier, info: project),
              case .muteProject(id) = NotificationService.response(action: "mute", info: project)
        else { return XCTFail("project buttons") }

        let server = DetectedServer(port: 5173, host: "::1", folder: "/Users/me/shop")
        let info: [String: Any] = ["port": 5173, "host": "::1", "folder": "/Users/me/shop"]
        guard case .addDomain(server) = NotificationService.response(action: "add-domain", info: info),
              case .hideServer(server) = NotificationService.response(action: "hide", info: info)
        else { return XCTFail("server buttons") }

        XCTAssertNil(NotificationService.response(action: UNNotificationDismissActionIdentifier, info: info))
        XCTAssertNil(NotificationService.response(action: "open", info: [:]))
    }
}
