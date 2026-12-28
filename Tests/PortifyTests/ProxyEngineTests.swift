import Network
import XCTest
@testable import Portify

/// Sends real traffic through the proxy to a small local server.
final class ProxyEngineTests: XCTestCase {
    private var engine: ProxyEngine!
    private var server: NWListener!
    private var port: UInt16 = 0
    private static let largeBody = Data((0..<8_000_000).map { UInt8(truncatingIfNeeded: $0 / 251) })

    override func setUp() async throws {
        let serverPort = try await startServer()
        let router = ProxyRouter()
        try await router.addRoute(domain: "app.localhost", host: "127.0.0.1", port: serverPort)
        try await router.addRoute(domain: "down.localhost", host: "127.0.0.1", port: 1)
        // Retry in case a randomly chosen port is taken.
        for attempt in 0..<5 {
            port = UInt16.random(in: 20000..<40000)
            engine = ProxyEngine(router: router, port: port)
            do { try await engine.start(); break } catch where attempt < 4 { continue }
        }
    }

    override func tearDown() async throws {
        engine.stop()
        server.cancel()
    }

    /// Browsers reuse connections. The second request used to hang until the server gave up.
    func testManyRequestsInARowAreFast() async throws {
        let session = URLSession(configuration: .ephemeral)
        let start = Date()
        for _ in 0..<30 {
            let (data, response) = try await session.data(for: request("app.localhost"))
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
            XCTAssertTrue(String(decoding: data, as: UTF8.self).hasPrefix("body=0"))
        }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testLargeUploadArrivesWhole() async throws {
        var upload = request("app.localhost")
        upload.httpMethod = "POST"
        let (data, _) = try await URLSession(configuration: .ephemeral).upload(for: upload, from: Data(count: 1_500_000))
        XCTAssertTrue(String(decoding: data, as: UTF8.self).hasPrefix("body=1500000"))
    }

    /// The end of a large response used to get stuck.
    func testLargeDownloadsArriveWhole() async throws {
        let session = URLSession(configuration: .ephemeral)
        for _ in 0..<10 {
            let (data, _) = try await session.data(for: request("app.localhost", path: "/large"))
            XCTAssertEqual(data, Self.largeBody)
        }
    }

    func testStoppedServerFailsQuickly() async throws {
        let start = Date()
        let (_, response) = try await URLSession(configuration: .ephemeral).data(for: request("down.localhost"))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 502)
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
    }

    func testSplitHeadAndUpgradeStayConnected() async throws {
        let client = NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: .tcp)
        client.start(queue: .global())
        defer { client.cancel() }
        try await send("GET / HTTP/1.1\r\nHost: app.loc", on: client)
        try await Task.sleep(for: .milliseconds(50))
        try await send("alhost\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n", on: client)
        let head = try await receive(on: client)
        XCTAssertTrue(head.hasPrefix("HTTP/1.1 101"), head)
        for message in ["one", "two"] {
            try await send(message, on: client)
            let reply = try await receive(on: client)
            XCTAssertEqual(reply, message)
        }
    }

    func testForwardedHeaders() throws {
        func forward(_ text: String) throws -> String {
            let data = Data(text.utf8)
            let head = try XCTUnwrap(HTTPRequestHead.parse(from: data))
            return String(decoding: ProxySession.forwardedRequest(data, request: head, host: "a.localhost"), as: UTF8.self)
        }
        let normal = try forward("POST /x HTTP/1.1\r\nHost: a.localhost\r\nConnection: keep-alive\r\nX-Forwarded-For: 9.9.9.9\r\n\r\nBODY")
        XCTAssertTrue(normal.contains("\r\nConnection: close\r\n"))
        XCTAssertFalse(normal.contains("keep-alive"))
        XCTAssertFalse(normal.contains("9.9.9.9"))
        XCTAssertTrue(normal.hasSuffix("\r\n\r\nBODY"))

        let upgrade = try forward("GET / HTTP/1.1\r\nHost: a.localhost\r\nConnection: Upgrade\r\nUpgrade: websocket\r\n\r\n")
        XCTAssertTrue(upgrade.contains("\r\nConnection: Upgrade\r\n"))
        XCTAssertFalse(upgrade.contains("Connection: close"))
    }

    // MARK: - Helpers

    private func request(_ host: String, path: String = "/") -> URLRequest {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(port)\(path)")!, timeoutInterval: 10)
        request.setValue(host, forHTTPHeaderField: "Host")
        return request
    }

    private func send(_ text: String, on connection: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            connection.send(content: Data(text.utf8), completion: .contentProcessed { error in
                if let error { done.resume(throwing: error) } else { done.resume() }
            })
        }
    }

    private func receive(on connection: NWConnection) async throws -> String {
        try await withCheckedThrowingContinuation { done in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, error in
                if let error { done.resume(throwing: error) } else { done.resume(returning: String(decoding: data ?? Data(), as: UTF8.self)) }
            }
        }
    }

    /// Replies with the size of the body it received, or echoes after an upgrade.
    private func startServer() async throws -> UInt16 {
        server = try NWListener(using: .tcp, on: .any)
        server.newConnectionHandler = { connection in
            connection.start(queue: .global())
            Self.serve(connection, received: Data())
        }
        return await withCheckedContinuation { ready in
            server.stateUpdateHandler = { [server] state in
                if case .ready = state { ready.resume(returning: server!.port!.rawValue) }
            }
            server.start(queue: .global())
        }
    }

    private static func serve(_ connection: NWConnection, received: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
            let received = received + (data ?? Data())
            if let head = HTTPRequestHead.parse(from: received), let end = received.firstRange(of: Data("\r\n\r\n".utf8)) {
                func header(_ name: String) -> String? { head.headers.first { $0.name.lowercased() == name }?.value }
                if header("upgrade") != nil {
                    connection.send(content: Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n\r\n".utf8), completion: .idempotent)
                    return echo(connection)
                }
                let bodySize = received.count - end.upperBound
                if bodySize >= Int(header("content-length") ?? "0")! {
                    let body = head.path == "/large" ? largeBody : Data("body=\(bodySize)".utf8)
                    let reply = Data("HTTP/1.1 200 OK\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body
                    return connection.send(content: reply, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
                }
            }
            if isComplete || error != nil { return connection.cancel() }
            serve(connection, received: received)
        }
    }

    private static func echo(_ connection: NWConnection) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, isComplete, error in
            guard let data, !isComplete, error == nil else { return connection.cancel() }
            connection.send(content: data, completion: .idempotent)
            echo(connection)
        }
    }
}
