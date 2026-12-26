import XCTest
@testable import Portify

final class ServerDetectorTests: XCTestCase {
    func testParsesListeners() {
        let output = """
        p10
        cnode
        f1
        n*:3000
        p11
        cnode
        f1
        n[::1]:5173
        p12
        cpython
        f1
        n[::1]:8000
        f2
        n127.0.0.1:8000
        p13
        chelper
        f1
        n127.0.0.1:55000
        f2
        n192.168.1.4:9000
        """
        XCTAssertEqual(ServerDetector.parseListeners(output), [
            .init(pid: 10, command: "node", port: 3000, host: "127.0.0.1"),
            .init(pid: 11, command: "node", port: 5173, host: "::1"),
            .init(pid: 12, command: "python", port: 8000, host: "127.0.0.1"),
        ])
    }

    func testFolderParsingAndFilter() {
        XCTAssertEqual(ServerDetector.parseFolders("p7\nfcwd\nn/Users/me/My App\n"), [7: "/Users/me/My App"])
        XCTAssertTrue(ServerDetector.isProjectFolder("/Users/me/code/app", home: "/Users/me"))
        for folder in ["/", "/Users/me", "/Users/me/Library/X", "/Users/me/.vscode/x", "/Users/meg/app"] {
            XCTAssertFalse(ServerDetector.isProjectFolder(folder, home: "/Users/me"), folder)
        }
    }

    func testSuggestions() {
        let nested = DetectedServer(port: 8081, host: "127.0.0.1", folder: "/Users/me/Shop App/mobile")
        XCTAssertEqual(nested.suggestedName, "Shop App Mobile")
        XCTAssertEqual(nested.suggestedDomainPrefix, "shop-app-mobile")
        XCTAssertEqual(DetectedServer(port: 1, host: "::1", folder: "/Users/me/Orders").suggestedName, "Orders")
    }
}
