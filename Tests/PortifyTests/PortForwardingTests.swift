import XCTest
@testable import Portify

final class PortForwardingTests: XCTestCase {
    func testScriptsAreValidBash() throws {
        for script in [PortForwardingScripts.install, PortForwardingScripts.remove] {
            XCTAssertTrue(script.hasPrefix("#!/bin/bash\nset -e\n"))
            XCTAssertFalse(script.contains("#("), "unfilled placeholder")
            let process = Process()
            let input = Pipe()
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            process.arguments = ["-n"]
            process.standardInput = input
            try process.run()
            input.fileHandleForWriting.write(Data(script.utf8))
            try input.fileHandleForWriting.close()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
    }

    func testDaemonOnlyRunsPfctlAtStartup() throws {
        let plist = try XCTUnwrap(PropertyListSerialization.propertyList(
            from: Data(PortForwardingScripts.daemonPlist.utf8), format: nil
        ) as? [String: Any])
        XCTAssertEqual(plist["Label"] as? String, PortForwardingScripts.daemonLabel)
        XCTAssertEqual(plist["RunAtLoad"] as? Bool, true)
        XCTAssertNil(plist["KeepAlive"])
        XCTAssertEqual(
            plist["ProgramArguments"] as? [String],
            ["/sbin/pfctl", "-E", "-a", "portify", "-f", PortForwardingScripts.anchorPath]
        )
    }
}
