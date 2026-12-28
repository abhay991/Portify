import Security
import XCTest
@testable import Portify

final class LocalCertificatesTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("portify-tests-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func setUpAuthority(endings: [String] = [".localhost", ".test"], serverDays: Int = 397) async throws -> LocalCertificates {
        let certificates = LocalCertificates(directory: directory, serverDays: serverDays)
        _ = try await certificates.preparePendingAuthority(endings: endings)
        try await certificates.usePendingAuthority()
        return certificates
    }

    private func leaf(_ certificate: LocalCertificates.ServerCertificate) throws -> SecCertificate {
        var result: SecCertificate?
        SecIdentityCopyCertificate(certificate.identity, &result)
        return try XCTUnwrap(result)
    }

    func testListsEveryDomain() async throws {
        let certificates = try await setUpAuthority()
        let domains = ["store.localhost", "api.dev.localhost", "my_app.localhost", "admin.test"]
        let server = try await certificates.serverCertificate(for: domains)
        let authority = await certificates.authority()
        let authorityCertificate = try XCTUnwrap(authority).certificate
        for domain in domains + [LocalCertificates.checkDomain] {
            XCTAssertTrue(LocalCertificates.isValid(try leaf(server), for: domain, authority: authorityCertificate), domain)
        }
        XCTAssertFalse(LocalCertificates.isValid(try leaf(server), for: "other.localhost", authority: authorityCertificate))
    }

    /// Even with the authority's key, nobody can make a certificate for a real website or an IP address.
    func testAuthorityCannotVouchForRealWebsites() async throws {
        let certificates = try await setUpAuthority()
        let found = await certificates.authority()
        let authority = try XCTUnwrap(found).certificate
        for (name, host, isAllowed) in [
            ("DNS:shop.test", "shop.test", true),
            ("DNS:example.com", "example.com", false),
            ("DNS:shop.test,DNS:example.com", "example.com", false),
            ("IP:93.184.216.34", "93.184.216.34", false),
        ] {
            let forged = try forge(name)
            XCTAssertEqual(LocalCertificates.isValid(forged, for: host, authority: authority), isAllowed, name)
        }
    }

    func testSkipsDomainsItCannotCover() async throws {
        let certificates = try await setUpAuthority()
        let server = try await certificates.serverCertificate(for: ["a.localhost", "b.loc", "bad,DNS:x.localhost", "$HOME.localhost", "a\nb.localhost"])
        XCTAssertEqual(server.domains, ["a.localhost", LocalCertificates.checkDomain])
    }

    func testReusedUntilDomainsChange() async throws {
        let certificates = try await setUpAuthority()
        let first = try await certificates.serverCertificate(for: ["a.localhost"])
        let same = try await certificates.serverCertificate(for: ["A.localhost"])
        XCTAssertEqual(first.id, same.id)

        let reopened = try await LocalCertificates(directory: directory).serverCertificate(for: ["a.localhost"])
        XCTAssertEqual(try leaf(reopened), try leaf(first))

        let changed = try await certificates.serverCertificate(for: ["a.localhost", "b.localhost"])
        XCTAssertNotEqual(changed.id, first.id)
    }

    func testRenewsBeforeExpiry() async throws {
        let certificates = try await setUpAuthority(serverDays: 20)
        let first = try await certificates.serverCertificate(for: ["a.localhost"])
        let second = try await certificates.serverCertificate(for: ["a.localhost"])
        XCTAssertNotEqual(try leaf(first), try leaf(second))
    }

    func testReplacesDamagedOrMissingServerFiles() async throws {
        _ = try await setUpAuthority().serverCertificate(for: ["a.localhost"])
        for name in ["server.pem", "server.key", "server.json"] {
            for damage in [Data("damaged".utf8), nil] {
                let file = directory.appendingPathComponent(name)
                try FileManager.default.removeItem(at: file)
                try damage?.write(to: file)
                let server = try await LocalCertificates(directory: directory).serverCertificate(for: ["a.localhost"])
                XCTAssertEqual(server.domains.first, "a.localhost", name)
            }
        }
    }

    func testDamagedAuthorityFailsCleanly() async throws {
        _ = try await setUpAuthority()
        try Data("damaged".utf8).write(to: directory.appendingPathComponent("authority.key"))
        do {
            _ = try await LocalCertificates(directory: directory).serverCertificate(for: ["a.localhost"])
            XCTFail("Should have failed")
        } catch {}
        try Data("damaged".utf8).write(to: directory.appendingPathComponent("authority.pem"))
        let authority = await LocalCertificates(directory: directory).authority()
        XCTAssertNil(authority)
    }

    func testCancelledSetupChangesNothing() async throws {
        let certificates = try await setUpAuthority()
        let before = await certificates.authority()
        _ = try await certificates.preparePendingAuthority(endings: [".localhost", ".loc"])
        await certificates.discardPendingAuthority()
        let after = await certificates.authority()
        XCTAssertEqual(before?.certificate, after?.certificate)
        XCTAssertEqual(after?.covers("a.loc"), false)
    }

    func testFilesArePrivateAndRemovable() async throws {
        let certificates = try await setUpAuthority()
        _ = try await certificates.serverCertificate(for: ["a.localhost"])
        func permissions(_ path: String) throws -> Int? {
            try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int
        }
        XCTAssertEqual(try permissions(directory.path), 0o700)
        for key in ["authority.key", "server.key"] {
            XCTAssertEqual(try permissions(directory.appendingPathComponent(key).path), 0o600)
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        XCTAssertEqual(files, ["authority.json", "authority.key", "authority.pem", "server.json", "server.key", "server.pem"])
        try await certificates.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        try await certificates.removeAll()
    }

    /// macOS 14 can't import keys into memory, so it uses a temporary keychain.
    func testBothWaysOfLoadingKeys() async throws {
        _ = try await setUpAuthority().serverCertificate(for: ["a.localhost"])
        let pkcs12 = try openSSL([
            "pkcs12", "-export", "-inkey", directory.appendingPathComponent("server.key").path,
            "-in", directory.appendingPathComponent("server.pem").path, "-passout", "pass:test",
        ])
        for inMemory in [true, false] {
            let identity = try LocalCertificates.identity(fromPKCS12: pkcs12, password: "test", inMemory: inMemory)
            var key: SecKey?
            SecIdentityCopyPrivateKey(identity, &key)
            let signature = SecKeyCreateSignature(
                try XCTUnwrap(key), .ecdsaSignatureMessageX962SHA256, Data("hello".utf8) as CFData, nil
            )
            XCTAssertNotNil(signature, "in memory: \(inMemory)")
        }
    }

    // MARK: - Helpers

    private func forge(_ names: String) throws -> SecCertificate {
        func path(_ name: String) -> String { directory.appendingPathComponent(name).path }
        try "[req]\ndistinguished_name=n\nprompt=no\n[n]\nCN=x\n[e]\nextendedKeyUsage=serverAuth\nsubjectAltName=\(names)\n"
            .write(toFile: path("f.cnf"), atomically: true, encoding: .utf8)
        _ = try openSSL(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", path("f.key")])
        _ = try openSSL(["req", "-new", "-config", path("f.cnf"), "-key", path("f.key"), "-out", path("f.csr")])
        let der = try openSSL([
            "x509", "-req", "-sha256", "-in", path("f.csr"), "-CA", path("authority.pem"), "-CAkey", path("authority.key"),
            "-set_serial", "7", "-days", "90", "-extfile", path("f.cnf"), "-extensions", "e", "-outform", "DER",
        ])
        return try XCTUnwrap(SecCertificateCreateWithData(nil, der as CFData))
    }

    private func openSSL(_ arguments: [String]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return data
    }
}
