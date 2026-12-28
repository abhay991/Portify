import Network
import XCTest
@testable import Portify

/// Repeats every traffic test over HTTPS, and checks that HTTPS can't disturb HTTP.
final class SecureProxyEngineTests: ProxyEngineTests {
    private var directory: URL!
    private var certificates: LocalCertificates!
    private var authority: LocalCertificates.Authority!

    override var isSecure: Bool { true }

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("portify-tests-\(UUID().uuidString)")
        certificates = LocalCertificates(directory: directory)
        authority = try await certificates.preparePendingAuthority(endings: [".localhost"])
        try await certificates.usePendingAuthority()
        try await super.setUp()
    }

    override func tearDown() async throws {
        try await super.tearDown()
        try? FileManager.default.removeItem(at: directory)
    }

    override func startSecureIfNeeded() async throws {
        try await engine.startSecure(with: certificates.serverCertificate(for: ["app.localhost", "down.localhost"]))
    }

    override func makeSession() -> URLSession {
        URLSession(configuration: .ephemeral, delegate: TrustOnly(authority.certificate), delegateQueue: nil)
    }

    override var clientTLS: NWProtocolTLS.Options? {
        let tls = NWProtocolTLS.Options()
        let authority = authority.certificate
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, "app.localhost")
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, done in
            let trust = sec_trust_copy_ref(trust).takeRetainedValue()
            SecTrustSetAnchorCertificates(trust, [authority] as CFArray)
            done(SecTrustEvaluateWithError(trust, nil))
        }, .global())
        return tls
    }

    /// Adding a project remakes the certificate. Live reload in other tabs must carry on.
    override func whileUpgraded() async throws {
        let before = engine.secureCertificateID
        try await engine.startSecure(with: certificates.serverCertificate(for: ["app.localhost", "new.localhost"]))
        XCTAssertNotEqual(engine.secureCertificateID, before)
        let (_, response) = try await makeSession().data(for: request("app.localhost"))
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    func testHTTPSCanBeSwappedManyTimes() async throws {
        for index in 0..<10 {
            try await engine.startSecure(with: certificates.serverCertificate(for: ["app.localhost", "p\(index).localhost"]))
            let (_, response) = try await makeSession().data(for: request("app.localhost"))
            XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        }
    }

    func testHTTPKeepsWorkingWithoutHTTPS() async throws {
        try await assertHTTPWorks()
        engine.stopSecure()
        XCTAssertNil(engine.secureCertificateID)
        try await assertHTTPWorks()
    }

    func testPortInUseOnlyStopsHTTPS() async throws {
        let certificate = try await certificates.serverCertificate(for: ["app.localhost"])
        let other = ProxyEngine(router: ProxyRouter(), port: httpPort + 2, securePort: port)
        try await other.start()
        defer { other.stop() }
        do {
            try await other.startSecure(with: certificate)
            XCTFail("The port is taken")
        } catch {}
        XCTAssertNil(other.secureCertificateID)
        XCTAssertEqual(other.state, .running)
        try await assertHTTPWorks()
    }

    /// This Mac was never asked to trust the test authority.
    func testCheckNoticesMissingTrust() async throws {
        let untrusted = await CertificateTrust.check(port: port)
        XCTAssertEqual(untrusted, .untrusted)
        engine.stopSecure()
        try await Task.sleep(for: .milliseconds(100))
        let stopped = await CertificateTrust.check(port: port)
        XCTAssertEqual(stopped, .unreachable)
    }

    func testForwardsSecureProtocol() throws {
        let data = Data("GET / HTTP/1.1\r\nHost: a.localhost\r\nX-Forwarded-Proto: http\r\n\r\n".utf8)
        let head = try XCTUnwrap(HTTPRequestHead.parse(from: data))
        let text = String(
            decoding: ProxySession.forwardedRequest(data, request: head, host: "a.localhost", isSecure: true), as: UTF8.self
        )
        XCTAssertTrue(text.contains("\r\nX-Forwarded-Proto: https\r\n"))
        XCTAssertFalse(text.contains("X-Forwarded-Proto: http\r\n"))
    }

    private func assertHTTPWorks() async throws {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:\(httpPort)/")!, timeoutInterval: 5)
        request.setValue("app.localhost", forHTTPHeaderField: "Host")
        let (_, response) = try await URLSession(configuration: .ephemeral).data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }
}

/// Accepts only certificates from the test authority, checked for the domain being tested.
private final class TrustOnly: NSObject, URLSessionDelegate {
    private let authority: SecCertificate
    init(_ authority: SecCertificate) { self.authority = authority }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard let trust = challenge.protectionSpace.serverTrust,
              let certificate = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first,
              LocalCertificates.isValid(certificate, for: "app.localhost", authority: authority)
        else { return (.cancelAuthenticationChallenge, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }
}
