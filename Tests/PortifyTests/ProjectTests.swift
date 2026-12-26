import XCTest
@testable import Portify

final class ProjectTests: XCTestCase {

    // MARK: - Defaults

    func testDefaultValues() {
        let project = Project(name: "Test", domain: "test.localhost", port: 3000)
        XCTAssertEqual(project.host, "127.0.0.1")
        XCTAssertEqual(project.protocolType, "http")
        XCTAssertNil(project.description)
        XCTAssertTrue(project.isEnabled)
        XCTAssertFalse(project.id.uuidString.isEmpty)
    }

    // MARK: - Computed URLs

    func testFullURL() {
        let project = Project(name: "App", domain: "app.localhost", port: 3000)
        XCTAssertEqual(project.fullURL, "http://app.localhost")
        XCTAssertEqual(project.url, project.fullURL)
    }

    func testFullURLWithHTTPS() {
        let project = Project(name: "Secure", domain: "secure.localhost", port: 443, protocolType: "https")
        XCTAssertEqual(project.fullURL, "https://secure.localhost")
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

    func testInvalidProtocolThrows() {
        let project = Project(name: "App", domain: "app.localhost", port: 3000, protocolType: "ftp")
        XCTAssertThrowsError(try project.validate()) { error in
            XCTAssertEqual(error as? Project.ValidationError, .invalidProtocol)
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
            protocolType: "https",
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
        XCTAssertEqual(decoded.protocolType, original.protocolType)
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
