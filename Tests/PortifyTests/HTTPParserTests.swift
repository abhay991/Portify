import XCTest
@testable import Portify

final class HTTPParserTests: XCTestCase {

    private func makeRequest(_ raw: String) -> Data {
        Data(raw.utf8)
    }

    // MARK: - Valid Requests

    func testParseGET() {
        let raw = "GET /index.html HTTP/1.1\r\nHost: example.localhost\r\n\r\n"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))

        XCTAssertNotNil(head)
        XCTAssertEqual(head?.method, "GET")
        XCTAssertEqual(head?.path, "/index.html")
        XCTAssertEqual(head?.httpVersion, "HTTP/1.1")
    }

    func testParsePOSTWithBody() {
        let raw = "POST /api/data HTTP/1.1\r\nHost: api.localhost\r\nContent-Type: application/json\r\nContent-Length: 13\r\n\r\n{\"key\":\"val\"}"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))

        XCTAssertNotNil(head)
        XCTAssertEqual(head?.method, "POST")
        XCTAssertEqual(head?.path, "/api/data")
    }

    func testHostHeader() {
        let raw = "GET / HTTP/1.1\r\nHost: myapp.localhost\r\nAccept: */*\r\n\r\n"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))

        XCTAssertEqual(head?.host, "myapp.localhost")
    }

    func testHostHeaderCaseInsensitive() {
        let raw = "GET / HTTP/1.1\r\nhost: lower.localhost\r\n\r\n"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))

        XCTAssertEqual(head?.host, "lower.localhost")
    }

    func testNoHostHeader() {
        let raw = "GET / HTTP/1.1\r\nAccept: */*\r\n\r\n"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))

        XCTAssertNotNil(head)
        XCTAssertNil(head?.host)
    }

    func testQueryString() {
        let raw = "GET /search?q=hello&page=1 HTTP/1.1\r\nHost: app.localhost\r\n\r\n"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))

        XCTAssertNotNil(head)
        XCTAssertEqual(head?.path, "/search?q=hello&page=1")
    }

    // MARK: - All HTTP Methods

    func testAllMethods() {
        let methods = ["GET", "POST", "PUT", "PATCH", "DELETE", "OPTIONS", "HEAD", "CONNECT", "TRACE"]
        for method in methods {
            let raw = "\(method) / HTTP/1.1\r\nHost: test.localhost\r\n\r\n"
            let head = HTTPRequestHead.parse(from: makeRequest(raw))
            XCTAssertNotNil(head, "Method \(method) should parse")
            XCTAssertEqual(head?.method, method)
        }
    }

    // MARK: - Multiple Headers

    func testMultipleHeaders() {
        let raw = "GET / HTTP/1.1\r\nHost: app.localhost\r\nAccept: text/html\r\nUser-Agent: Test/1.0\r\nX-Custom: value\r\n\r\n"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))

        XCTAssertNotNil(head)
        XCTAssertEqual(head?.headers.count, 4)
    }

    func testHeaderWithColonInValue() {
        let raw = "GET / HTTP/1.1\r\nHost: app.localhost:8080\r\n\r\n"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))

        XCTAssertEqual(head?.host, "app.localhost:8080")
    }

    // MARK: - Invalid Requests

    func testInvalidNoTerminator() {
        let raw = "GET / HTTP/1.1\r\nHost: test.localhost"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))
        XCTAssertNil(head, "Missing \\r\\n\\r\\n should return nil")
    }

    func testInvalidMethod() {
        let raw = "INVALID / HTTP/1.1\r\nHost: test.localhost\r\n\r\n"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))
        XCTAssertNil(head, "Unknown method should return nil")
    }

    func testEmptyData() {
        let head = HTTPRequestHead.parse(from: Data())
        XCTAssertNil(head)
    }

    func testGarbageData() {
        let head = HTTPRequestHead.parse(from: Data([0xFF, 0xFE, 0x00, 0x01]))
        XCTAssertNil(head)
    }

    func testOnlyMethodNoPath() {
        let raw = "GET\r\n\r\n"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))
        XCTAssertNil(head, "Request line with only method should return nil")
    }

    // MARK: - HTTP Version

    func testHTTPVersionParsed() {
        let raw = "GET / HTTP/2.0\r\nHost: test.localhost\r\n\r\n"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))
        XCTAssertEqual(head?.httpVersion, "HTTP/2.0")
    }

    func testMissingVersionDefaultsTo11() {
        let raw = "GET /\r\nHost: test.localhost\r\n\r\n"
        let head = HTTPRequestHead.parse(from: makeRequest(raw))
        XCTAssertEqual(head?.httpVersion, "HTTP/1.1")
    }
}
