import XCTest
@testable import Portify

final class ProjectTests: XCTestCase {

    // MARK: - Defaults

    func testDefaultValues() {
        let project = Project(name: "Test", domain: "test.localhost", port: 3000)
        XCTAssertEqual(project.host, "127.0.0.1")
        XCTAssertNil(project.description)
        XCTAssertTrue(project.isEnabled)
        XCTAssertFalse(project.id.uuidString.isEmpty)
    }

    // MARK: - Computed URLs

    func testURL() {
        XCTAssertEqual(Project.url(domain: "app.localhost", isSecure: false), "http://app.localhost")
        XCTAssertEqual(Project.url(domain: "app.localhost", isSecure: true), "https://app.localhost")
    }

    /// Projects saved or exported by older versions have a protocol, which is now ignored.
    func testLoadsProjectWithOldProtocol() throws {
        let json = """
        {"id":"\(UUID().uuidString)","name":"Old","domain":"old.localhost","host":"127.0.0.1","port":3000,
         "protocolType":"https","isEnabled":true,"createdAt":0}
        """
        XCTAssertEqual(try JSONDecoder().decode(Project.self, from: Data(json.utf8)).domain, "old.localhost")
    }

    func testDestinationURL() {
        let project = Project(name: "App", domain: "app.localhost", host: "127.0.0.1", port: 8080)
        XCTAssertEqual(project.destinationURL, "http://127.0.0.1:8080")
    }

    // MARK: - Validation

    func testValidProject() throws {
        let project = Project(name: "Valid", domain: "valid.localhost", port: 3000)
        XCTAssertNoThrow(try project.validate())
    }

    func testValidTestDomain() throws {
        let project = Project(name: "Test", domain: "myapp.test", port: 3000)
        XCTAssertNoThrow(try project.validate())
    }

    func testValidLocalhostAlone() throws {
        let project = Project(name: "Root", domain: "localhost", port: 80)
        XCTAssertNoThrow(try project.validate())
    }

    func testEmptyNameThrows() {
        let project = Project(name: "", domain: "app.localhost", port: 3000)
        XCTAssertThrowsError(try project.validate()) { error in
            XCTAssertTrue(error is Project.ValidationError)
            XCTAssertEqual(error as? Project.ValidationError, .nameEmpty)
        }
    }

    func testWhitespaceOnlyNameThrows() {
        let project = Project(name: "   ", domain: "app.localhost", port: 3000)
        XCTAssertThrowsError(try project.validate()) { error in
            XCTAssertEqual(error as? Project.ValidationError, .nameEmpty)
        }
    }

    func testEmptyDomainThrows() {
        let project = Project(name: "App", domain: "", port: 3000)
        XCTAssertThrowsError(try project.validate()) { error in
            XCTAssertEqual(error as? Project.ValidationError, .domainEmpty)
        }
    }

    func testInvalidDomainThrows() {
        let project = Project(name: "App", domain: "app.com", port: 3000)
        XCTAssertThrowsError(try project.validate()) { error in
            XCTAssertEqual(error as? Project.ValidationError, .domainInvalid)
        }
    }

    func testPortZeroThrows() {
        let project = Project(name: "App", domain: "app.localhost", port: 0)
        XCTAssertThrowsError(try project.validate()) { error in
            XCTAssertEqual(error as? Project.ValidationError, .portOutOfRange)
        }
    }

    func testPortTooHighThrows() {
        let project = Project(name: "App", domain: "app.localhost", port: 70000)
        XCTAssertThrowsError(try project.validate()) { error in
            XCTAssertEqual(error as? Project.ValidationError, .portOutOfRange)
        }
    }

    func testNegativePortThrows() {
        let project = Project(name: "App", domain: "app.localhost", port: -1)
        XCTAssertThrowsError(try project.validate()) { error in
            XCTAssertEqual(error as? Project.ValidationError, .portOutOfRange)
        }
    }

    func testEmptyHostThrows() {
        let project = Project(name: "App", domain: "app.localhost", host: "  ", port: 3000)
        XCTAssertThrowsError(try project.validate()) { error in
            XCTAssertEqual(error as? Project.ValidationError, .hostEmpty)
        }
    }

    func testBoundaryPorts() throws {
        let low = Project(name: "A", domain: "a.localhost", port: 1)
        XCTAssertNoThrow(try low.validate())

        let high = Project(name: "B", domain: "b.localhost", port: 65535)
        XCTAssertNoThrow(try high.validate())
    }

    // MARK: - Codable

    func testCodableRoundTrip() throws {
        let original = Project(
            name: "Roundtrip",
            domain: "rt.localhost",
            host: "10.0.0.1",
            port: 9090,
            description: "A test project",
            isEnabled: false
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(original)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Project.self, from: data)

        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.name, original.name)
        XCTAssertEqual(decoded.domain, original.domain)
        XCTAssertEqual(decoded.host, original.host)
        XCTAssertEqual(decoded.port, original.port)
        XCTAssertEqual(decoded.description, original.description)
        XCTAssertEqual(decoded.isEnabled, original.isEnabled)
    }

    // MARK: - Hashable / Equatable

    func testHashable() {
        let a = Project(name: "A", domain: "a.localhost", port: 3000)
        let b = Project(name: "B", domain: "b.localhost", port: 4000)
        let set: Set<Project> = [a, b, a]
        XCTAssertEqual(set.count, 2)
    }
}
