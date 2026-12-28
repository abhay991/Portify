import Foundation
import Security

/// Creates and renews the certificates that let this Mac open local domains over HTTPS.
///
/// Each Mac has its own authority, which can only vouch for local endings, and one server
/// certificate listing every project. Files are readable only by the user. They aren't in the
/// keychain because Portify's signature changes with every build, so macOS would keep asking.
actor LocalCertificates {
    struct Authority: @unchecked Sendable {
        let certificate: SecCertificate
        /// Such as `.localhost` and `.test`.
        let endings: [String]

        func covers(_ domain: String) -> Bool { LocalCertificates.endings(endings, cover: domain) }
    }

    struct ServerCertificate: @unchecked Sendable {
        /// Changes whenever the certificate is remade.
        let id: UUID
        let identity: SecIdentity
        let domains: [String]
    }

    enum Failure: LocalizedError {
        case noAuthority
        case openSSL(String)
        case unusable

        var errorDescription: String? {
            switch self {
            case .noAuthority: "HTTPS isn't set up."
            case .openSSL(let message): "The certificate couldn't be created: \(message)"
            case .unusable: "The certificate files are damaged."
            }
        }
    }

    /// Always in the certificate, so there is a name to test HTTPS with.
    static let checkDomain = "portify.localhost"
    static let authorityName = "Portify Local Authority"
    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Portify/Certificates", isDirectory: true)
    }

    private struct AuthorityInfo: Codable {
        let endings: [String]
        let expires: Date
    }

    private struct ServerInfo: Codable {
        let domains: [String]
        let expires: Date
    }

    private let directory: URL
    private let serverDays: Int
    private var current: (certificate: ServerCertificate, expires: Date)?
    private static let renewalWindow: TimeInterval = 30 * 86_400
    private static let authorityDays = 3650

    /// Apple rejects certificates from a user's own authority that last more than 825 days.
    init(directory: URL = defaultDirectory, serverDays: Int = 397) {
        self.directory = directory
        self.serverDays = serverDays
    }

    private var pending: URL { directory.appendingPathComponent("Pending", isDirectory: true) }

    // MARK: - Authority

    func authority() -> Authority? {
        guard let info: AuthorityInfo = Self.readInfo(directory.appendingPathComponent("authority.json")),
              info.expires > Date(),
              let certificate = Self.readCertificate(directory.appendingPathComponent("authority.pem")) else { return nil }
        return Authority(certificate: certificate, endings: info.endings)
    }

    /// Makes a new authority without using it yet, so a cancelled password prompt changes nothing.
    func preparePendingAuthority(endings: [String]) throws -> Authority {
        let endings = Array(Set(endings.filter(Self.isSafeEnding))).sorted()
        try? FileManager.default.removeItem(at: pending)
        try Self.makePrivateDirectory(directory)
        try Self.makePrivateDirectory(pending)

        // Without the IP exclusions, the authority could still vouch for any IP address.
        let permitted = endings.enumerated().map { "permitted;DNS.\($0.offset)=\($0.element.dropFirst())" }
        let config = """
        [req]
        distinguished_name=name
        prompt=no
        x509_extensions=authority
        [name]
        CN=\(Self.authorityName) \(Self.randomHex(bytes: 3))
        [authority]
        basicConstraints=critical,CA:TRUE,pathlen:0
        keyUsage=critical,keyCertSign
        extendedKeyUsage=serverAuth
        subjectKeyIdentifier=hash
        nameConstraints=critical,@limits
        [limits]
        \(permitted.joined(separator: "\n"))
        excluded;IP.0=0.0.0.0/0.0.0.0
        excluded;IP.1=0:0:0:0:0:0:0:0/0:0:0:0:0:0:0:0

        """
        let configURL = pending.appendingPathComponent("openssl.cnf")
        try config.write(to: configURL, atomically: true, encoding: .utf8)
        let key = pending.appendingPathComponent("authority.key")
        let pem = pending.appendingPathComponent("authority.pem")
        try Self.makeKey(at: key)
        try Self.openSSL([
            "req", "-new", "-x509", "-sha256", "-config", configURL.path, "-key", key.path,
            "-days", String(Self.authorityDays), "-set_serial", "0x\(Self.randomSerial())", "-out", pem.path,
        ])
        try Self.writeInfo(
            AuthorityInfo(endings: endings, expires: Self.date(inDays: Self.authorityDays)),
            to: pending.appendingPathComponent("authority.json")
        )
        guard let certificate = Self.readCertificate(pem) else { throw Failure.unusable }
        return Authority(certificate: certificate, endings: endings)
    }

    func discardPendingAuthority() {
        try? FileManager.default.removeItem(at: pending)
    }

    func usePendingAuthority() throws {
        for name in ["server.json", "server.pem", "server.key", "authority.json", "authority.pem", "authority.key"] {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
        current = nil
        for name in ["authority.key", "authority.pem", "authority.json"] {
            try FileManager.default.moveItem(
                at: pending.appendingPathComponent(name), to: directory.appendingPathComponent(name)
            )
        }
        discardPendingAuthority()
    }

    func removeAll() throws {
        current = nil
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        try FileManager.default.removeItem(at: directory)
    }

    // MARK: - Server Certificate

    /// Reuses the certificate unless the domains changed, it expires soon, or its files are damaged.
    /// Leaves out domains the authority can't vouch for: a single one would make browsers reject it.
    func serverCertificate(for domains: [String]) throws -> ServerCertificate {
        guard let authority = authority() else { throw Failure.noAuthority }
        let wanted = Set(domains.map { $0.lowercased() } + [Self.checkDomain])
            .filter { Self.isSafeDomain($0) && authority.covers($0) }
            .sorted()

        if let current, current.certificate.domains == wanted, !Self.expiresSoon(current.expires) {
            return current.certificate
        }
        if let info: ServerInfo = Self.readInfo(directory.appendingPathComponent("server.json")),
           info.domains == wanted, !Self.expiresSoon(info.expires),
           let saved = try? load(domains: wanted, authority: authority) {
            current = (saved, info.expires)
            return saved
        }
        // Apple's import silently leaves out the key for about 1 in 400 certificates, every time it's
        // given that one, so make another.
        var attemptsLeft = 5
        while true {
            attemptsLeft -= 1
            try makeServerCertificate(domains: wanted)
            do {
                let made = try load(domains: wanted, authority: authority)
                current = (made, Self.date(inDays: serverDays))
                return made
            } catch where attemptsLeft > 0 {}
        }
    }

    private func makeServerCertificate(domains: [String]) throws {
        func path(_ name: String) -> String { directory.appendingPathComponent(name).path }
        let names = domains.enumerated().map { "DNS.\($0.offset)=\($0.element)" }
        let config = """
        [req]
        distinguished_name=name
        prompt=no
        [name]
        CN=Portify
        [server]
        basicConstraints=critical,CA:FALSE
        keyUsage=critical,digitalSignature
        extendedKeyUsage=serverAuth
        authorityKeyIdentifier=keyid
        subjectAltName=@names
        [names]
        \(names.joined(separator: "\n"))

        """
        defer {
            for name in ["server.cnf", "server.csr"] { try? FileManager.default.removeItem(atPath: path(name)) }
        }
        try config.write(toFile: path("server.cnf"), atomically: true, encoding: .utf8)
        try? FileManager.default.removeItem(atPath: path("server.json"))
        try Self.makeKey(at: directory.appendingPathComponent("server.key"))
        try Self.openSSL(["req", "-new", "-config", path("server.cnf"), "-key", path("server.key"), "-out", path("server.csr")])
        try Self.openSSL([
            "x509", "-req", "-sha256", "-in", path("server.csr"), "-CA", path("authority.pem"), "-CAkey", path("authority.key"),
            "-set_serial", "0x\(Self.randomSerial())", "-days", String(serverDays),
            "-extfile", path("server.cnf"), "-extensions", "server", "-out", path("server.pem"),
        ])
        try Self.writeInfo(
            ServerInfo(domains: domains, expires: Self.date(inDays: serverDays)),
            to: directory.appendingPathComponent("server.json")
        )
    }

    private func load(domains: [String], authority: Authority) throws -> ServerCertificate {
        let pem = directory.appendingPathComponent("server.pem")
        guard let certificate = Self.readCertificate(pem),
              Self.isValid(certificate, for: Self.checkDomain, authority: authority.certificate) else { throw Failure.unusable }

        // The password only protects this in-memory copy, which is never written to disk.
        let password = Self.randomHex(bytes: 16)
        let pkcs12 = try Self.openSSL(
            ["pkcs12", "-export", "-inkey", directory.appendingPathComponent("server.key").path, "-in", pem.path, "-passout", "env:PORTIFY_PASSWORD"],
            environment: ["PORTIFY_PASSWORD": password]
        )
        let identity = try Self.identity(fromPKCS12: pkcs12, password: password)
        return ServerCertificate(id: UUID(), identity: identity, domains: domains)
    }

    // MARK: - Checks

    static func endings(_ endings: [String], cover domain: String) -> Bool {
        endings.contains { domain.lowercased().hasSuffix($0) }
    }

    /// Checks a certificate against the authority alone, whether or not the Mac trusts it yet.
    static func isValid(_ certificate: SecCertificate, for domain: String, authority: SecCertificate) -> Bool {
        var trust: SecTrust?
        SecTrustCreateWithCertificates(certificate, SecPolicyCreateSSL(true, domain as CFString), &trust)
        guard let trust else { return false }
        SecTrustSetAnchorCertificates(trust, [authority] as CFArray)
        SecTrustSetNetworkFetchAllowed(trust, false)
        return SecTrustEvaluateWithError(trust, nil)
    }

    /// These end up in a config file, so nothing but plain host names may get through.
    private static func isSafeDomain(_ domain: String) -> Bool {
        let label = "[a-z0-9_]([a-z0-9_-]{0,61}[a-z0-9_])?"
        return domain.count <= 253 && domain.range(of: "\\A\(label)(\\.\(label))+\\z", options: .regularExpression) != nil
    }

    private static func isSafeEnding(_ ending: String) -> Bool {
        ending.hasPrefix(".") && isSafeDomain("a" + ending)
    }

    private static func expiresSoon(_ date: Date) -> Bool {
        date.timeIntervalSinceNow < renewalWindow
    }

    // MARK: - Loading Keys

    static func identity(fromPKCS12 data: Data, password: String, inMemory: Bool = true) throws -> SecIdentity {
        var options: [CFString: Any] = [kSecImportExportPassphrase: password]
        var keychain: SecKeychain?
        defer { if let keychain { SecKeychainDelete(keychain) } }

        if #available(macOS 15, *), inMemory {
            options[kSecImportToMemoryOnly] = true
        } else {
            // macOS 14 can only import into a keychain. Use a throwaway one: the key keeps working
            // after it's deleted, and it's never added to the user's list of keychains.
            let path = FileManager.default.temporaryDirectory.appendingPathComponent("portify-\(UUID().uuidString).keychain").path
            guard SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &keychain) == errSecSuccess,
                  let keychain else { throw Failure.unusable }
            options[kSecImportExportKeychain] = keychain
        }

        var items: CFArray?
        guard SecPKCS12Import(data as CFData, options as CFDictionary, &items) == errSecSuccess,
              let identity = (items as? [[CFString: Any]])?.first?[kSecImportItemIdentity] else { throw Failure.unusable }
        return identity as! SecIdentity
    }

    // MARK: - Files

    private static func makePrivateDirectory(_ url: URL) throws {
        let permissions: [FileAttributeKey: Any] = [.posixPermissions: 0o700]
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true, attributes: permissions)
        try FileManager.default.setAttributes(permissions, ofItemAtPath: url.path)
    }

    private static func makeKey(at url: URL) throws {
        try? FileManager.default.removeItem(at: url)
        // Create it private first, so it's never readable by others, even briefly.
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try openSSL(["ecparam", "-name", "prime256v1", "-genkey", "-noout", "-out", url.path])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    private static func readCertificate(_ url: URL) -> SecCertificate? {
        guard let pem = try? String(contentsOf: url, encoding: .utf8),
              let start = pem.range(of: "-----BEGIN CERTIFICATE-----"),
              let end = pem.range(of: "-----END CERTIFICATE-----"), start.upperBound < end.lowerBound,
              let data = Data(base64Encoded: String(pem[start.upperBound..<end.lowerBound]), options: .ignoreUnknownCharacters)
        else { return nil }
        return SecCertificateCreateWithData(nil, data as CFData)
    }

    private static func readInfo<Info: Decodable>(_ url: URL) -> Info? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
    }

    private static func writeInfo(_ info: some Encodable, to url: URL) throws {
        try JSONEncoder().encode(info).write(to: url, options: .atomic)
    }

    private static func date(inDays days: Int) -> Date {
        Date().addingTimeInterval(Double(days) * 86_400)
    }

    private static func randomHex(bytes: Int) -> String {
        (0..<bytes).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }

    /// Starts with a fixed digit so the number is always positive and full length.
    private static func randomSerial() -> String { "4" + randomHex(bytes: 15) + "0" }

    @discardableResult
    private static func openSSL(_ arguments: [String], environment: [String: String] = [:]) throws -> Data {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
        process.arguments = arguments
        process.environment = environment
        let output = Pipe(), errors = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw Failure.openSSL(message.split(separator: "\n").last.map(String.init) ?? "openssl failed")
        }
        return data
    }
}
