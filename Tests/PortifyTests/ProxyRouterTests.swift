import XCTest
@testable import Portify

final class ProxyRouterTests: XCTestCase {

    private var router: ProxyRouter!

    override func setUp() async throws {
        router = ProxyRouter()
    }

    // MARK: - Add & Lookup

    func testAddAndLookup() async throws {
        try await router.addRoute(domain: "app.localhost", host: "127.0.0.1", port: 3000)
        let route = await router.lookupRoute(for: "app.localhost")
        XCTAssertNotNil(route)
        XCTAssertEqual(route?.host, "127.0.0.1")
        XCTAssertEqual(route?.port, 3000)
    }

    func testLookupUnknownDomain() async {
        let route = await router.lookupRoute(for: "unknown.localhost")
        XCTAssertNil(route)
    }

    // MARK: - Case Insensitive

    func testCaseInsensitiveLookup() async throws {
        try await router.addRoute(domain: "App.Localhost", host: "127.0.0.1", port: 3000)
        let route = await router.lookupRoute(for: "app.localhost")
        XCTAssertNotNil(route)
    }

    func testMixedCaseLookup() async throws {
        try await router.addRoute(domain: "myapp.localhost", host: "127.0.0.1", port: 4000)
        let route = await router.lookupRoute(for: "MyApp.Localhost")
        XCTAssertNotNil(route)
        XCTAssertEqual(route?.port, 4000)
    }

    // MARK: - Strip Port from Host Header

    func testStripPortFromHostHeader() async throws {
        try await router.addRoute(domain: "app.localhost", host: "127.0.0.1", port: 3000)
        let route = await router.lookupRoute(for: "app.localhost:80")
        XCTAssertNotNil(route)
        XCTAssertEqual(route?.port, 3000)
    }

    func testHostHeaderWithoutPort() async throws {
        try await router.addRoute(domain: "app.localhost", host: "127.0.0.1", port: 3000)
        let route = await router.lookupRoute(for: "app.localhost")
        XCTAssertNotNil(route)
    }

    // MARK: - Remove

    func testRemoveRoute() async throws {
        try await router.addRoute(domain: "app.localhost", host: "127.0.0.1", port: 3000)
        await router.removeRoute(domain: "app.localhost")
        let route = await router.lookupRoute(for: "app.localhost")
        XCTAssertNil(route)
    }

    func testRemoveNonExistentRoute() async {
        await router.removeRoute(domain: "nope.localhost")
        // Should not crash
    }

    // MARK: - Proxy Loop Detection

    func testProxyLoopDetection() async {
        await router.setProxyPort(80)
        do {
            try await router.addRoute(domain: "loop.localhost", host: "127.0.0.1", port: 80)
            XCTFail("Expected proxyLoop error")
        } catch let error as ProxyRouterError {
            if case .proxyLoop = error {} else {
                XCTFail("Expected .proxyLoop, got \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testProxyLoopWithLocalhost() async {
        await router.setProxyPort(80)
        do {
            try await router.addRoute(domain: "loop.localhost", host: "localhost", port: 80)
            XCTFail("Expected proxyLoop error")
        } catch let error as ProxyRouterError {
            if case .proxyLoop = error {} else {
                XCTFail("Expected .proxyLoop, got \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testNoProxyLoopDifferentPort() async throws {
        await router.setProxyPort(80)
        try await router.addRoute(domain: "safe.localhost", host: "127.0.0.1", port: 3000)
        let route = await router.lookupRoute(for: "safe.localhost")
        XCTAssertNotNil(route)
    }

    // MARK: - Update Routes (Bulk)

    func testUpdateRoutesBulk() async throws {
        try await router.addRoute(domain: "old.localhost", host: "127.0.0.1", port: 3000)

        try await router.updateRoutes([
            "new1.localhost": ProxyRoute(host: "127.0.0.1", port: 4000),
            "new2.localhost": ProxyRoute(host: "127.0.0.1", port: 5000),
        ])

        let old = await router.lookupRoute(for: "old.localhost")
        XCTAssertNil(old, "updateRoutes should replace all routes")

        let new1 = await router.lookupRoute(for: "new1.localhost")
        XCTAssertEqual(new1?.port, 4000)

        let new2 = await router.lookupRoute(for: "new2.localhost")
        XCTAssertEqual(new2?.port, 5000)
    }

    func testUpdateRoutesRejectsLoop() async {
        await router.setProxyPort(80)
        do {
            try await router.updateRoutes([
                "ok.localhost": ProxyRoute(host: "127.0.0.1", port: 3000),
                "bad.localhost": ProxyRoute(host: "127.0.0.1", port: 80),
            ])
            XCTFail("Expected proxyLoop error")
        } catch let error as ProxyRouterError {
            if case .proxyLoop = error {} else {
                XCTFail("Expected .proxyLoop, got \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    // MARK: - All Routes

    func testAllRoutes() async throws {
        try await router.addRoute(domain: "a.localhost", host: "127.0.0.1", port: 3000)
        try await router.addRoute(domain: "b.localhost", host: "127.0.0.1", port: 4000)

        let all = await router.allRoutes()
        XCTAssertEqual(all.count, 2)
    }

    // MARK: - Overwrite Existing Route

    func testAddOverwritesExisting() async throws {
        try await router.addRoute(domain: "app.localhost", host: "127.0.0.1", port: 3000)
        try await router.addRoute(domain: "app.localhost", host: "127.0.0.1", port: 9999)

        let route = await router.lookupRoute(for: "app.localhost")
        XCTAssertEqual(route?.port, 9999)
    }
}
