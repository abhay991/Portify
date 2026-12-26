import XCTest
@testable import Portify

final class DomainExtensionTests: XCTestCase {
    func testMatchingPrefersMostSpecificEnding() {
        XCTAssertEqual(DomainExtension.matching("shop.dev.localhost"), .devLocalhost)
        XCTAssertEqual(DomainExtension.matching("dev.localhost"), .localhost)
        XCTAssertEqual(DomainExtension.matching("Shop.Home.Arpa"), .homeArpa)
        XCTAssertNil(DomainExtension.matching("shop.com"))
        XCTAssertNil(DomainExtension.matching(".test"))
    }

    func testEveryEndingPassesProjectValidation() {
        for ending in DomainExtension.builtIn {
            XCTAssertNoThrow(try Project(name: "A", domain: "shop" + ending.rawValue, port: 3000).validate())
        }
    }

    func testCustomEndings() throws {
        XCTAssertEqual(try DomainExtension.custom(" LOC ").get().rawValue, ".loc")
        XCTAssertEqual(try DomainExtension.custom(".my-app").get().rawValue, ".my-app")
        XCTAssertEqual(DomainExtension.matching("shop.loc")?.rawValue, ".loc")
        XCTAssertNoThrow(try Project(name: "A", domain: "shop.loc", port: 3000).validate())
        XCTAssertNotNil(LocalDNSServer.response(to: query("shop.loc", type: 1)))
    }

    func testCustomEndingsRejectRealReservedAndUnsafeValues() {
        for real in ["com", ".dev", "in", "zz", "xn--p1ai"] {
            guard case .failure(.realWebsiteEnding) = DomainExtension.custom(real) else {
                XCTFail("\(real) accepted"); continue
            }
        }
        XCTAssertEqual(DomainExtension.custom("local"), .failure(.reserved(".local")))
        for bad in ["", ".", "a", "a.b", "-ab", "ab-", "1ab", "a b", "a'b", "a/../b", "ab\n", "caf\u{e9}"] {
            XCTAssertEqual(DomainExtension.custom(bad), .failure(.invalidFormat), bad)
            XCTAssertNil(DomainExtension(rawValue: "." + bad), bad)
        }
    }

    func testSettingsSavedBeforeCustomEndingsStillLoad() throws {
        let old = """
        {"appearance":"dark","autoStartProxy":true,"defaultBrowser":"","defaultExtension":".test",
         "defaultPort":80,"portMonitoringEnabled":true,"startAtLogin":false}
        """
        var settings = try JSONDecoder().decode(AppSettings.self, from: Data(old.utf8))
        XCTAssertEqual(settings.defaultExtension, .test)
        settings.customExtensions = [try DomainExtension.custom("loc").get()]
        let copy = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(copy, settings)
    }

    func testDNSAnswersOwnedNamesWithLoopback() throws {
        let reply = [UInt8](try XCTUnwrap(LocalDNSServer.response(to: query("shop.test", type: 1))))
        XCTAssertEqual(Array(reply[0...1]), [0x12, 0x34])
        XCTAssertEqual(reply[3] & 0x0F, 0)
        XCTAssertEqual(reply[7], 1)
        XCTAssertEqual(Array(reply.suffix(4)), [127, 0, 0, 1])
    }

    func testDNSGivesEmptyAnswerForIPv6AndRefusesOtherNames() throws {
        let ipv6 = [UInt8](try XCTUnwrap(LocalDNSServer.response(to: query("shop.test", type: 28))))
        XCTAssertEqual(ipv6[3] & 0x0F, 0)
        XCTAssertEqual(ipv6[7], 0)

        let other = [UInt8](try XCTUnwrap(LocalDNSServer.response(to: query("example.com", type: 1))))
        XCTAssertEqual(other[3] & 0x0F, 5)
        XCTAssertEqual(other[7], 0)
    }

    func testDNSIgnoresMalformedPackets() {
        let valid = query("shop.test", type: 1)
        for length in 0..<valid.count {
            XCTAssertNil(LocalDNSServer.response(to: valid.prefix(length)))
        }
    }

    /// A refused connection used to leave the check waiting forever, which blocked proxy startup.
    func testClosedPortReportsStopped() async {
        let done = expectation(description: "port check returns")
        Task {
            let statuses = await PortMonitor().checkAllPorts([1, 2])
            XCTAssertEqual(statuses, [1: .stopped, 2: .stopped])
            done.fulfill()
        }
        await fulfillment(of: [done], timeout: 5)
    }

    private func query(_ name: String, type: UInt8) -> Data {
        var bytes: [UInt8] = [0x12, 0x34, 0x01, 0, 0, 1, 0, 0, 0, 0, 0, 0]
        for label in name.split(separator: ".") {
            bytes.append(UInt8(label.utf8.count))
            bytes += Array(label.utf8)
        }
        return Data(bytes + [0, 0, type, 0, 1])
    }
}
