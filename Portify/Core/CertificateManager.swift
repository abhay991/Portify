import Foundation
import Security

enum CertificateError: LocalizedError, Sendable {
    case keyGenerationFailed(OSStatus)
    case keyStoreFailed(OSStatus)
    case keyLoadFailed
    case certificateCreationFailed
    case certificateStoreFailed(OSStatus)
    case certificateLoadFailed
    case signingFailed(OSStatus)
    case caNotInitialized
    case domainEmpty
    case keychainDeleteFailed(OSStatus)
    case trustCheckFailed(OSStatus)
    case invalidCertificateData

    var errorDescription: String? {
        switch self {
        case .keyGenerationFailed(let s): "Key generation failed (OSStatus \(s))"
        case .keyStoreFailed(let s): "Failed to store key in Keychain (OSStatus \(s))"
        case .keyLoadFailed: "Failed to load key from Keychain"
        case .certificateCreationFailed: "Failed to create certificate from DER data"
        case .certificateStoreFailed(let s): "Failed to store certificate in Keychain (OSStatus \(s))"
        case .certificateLoadFailed: "Failed to load certificate from Keychain"
        case .signingFailed(let s): "Certificate signing failed (OSStatus \(s))"
        case .caNotInitialized: "Certificate Authority has not been initialized"
        case .domainEmpty: "Domain must not be empty"
        case .keychainDeleteFailed(let s): "Failed to delete from Keychain (OSStatus \(s))"
        case .trustCheckFailed(let s): "Trust settings check failed (OSStatus \(s))"
        case .invalidCertificateData: "Invalid certificate data"
        }
    }
}

actor CertificateManager {

    private static let caKeyTag = "com.portify.localCA.key"
    private static let caLabel = "Portify Local CA"
    private static let domainKeyPrefix = "com.portify.domain."
    private static let domainCertPrefix = "Portify: "

    private var caPrivateKey: SecKey?
    private var caCertificate: SecCertificate?
    private var cachedDomainCerts: [String: SecCertificate] = [:]

    // MARK: - CA Lifecycle

    func initialize() throws {
        if let loaded = try? loadCA() {
            self.caPrivateKey = loaded.key
            self.caCertificate = loaded.cert
            return
        }
        let (key, cert) = try generateCA()
        self.caPrivateKey = key
        self.caCertificate = cert
    }

    var isInitialized: Bool {
        caPrivateKey != nil && caCertificate != nil
    }

    // MARK: - CA Generation

    private func generateCA() throws -> (SecKey, SecCertificate) {
        let privateKey = try generateKeyPair(tag: Self.caKeyTag)

        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw CertificateError.keyGenerationFailed(-1)
        }

        let now = Date()
        let expiry = Calendar.current.date(byAdding: .year, value: 10, to: now)!

        let issuer = DERBuilder.buildName(commonName: Self.caLabel, org: "Portify")
        let subject = issuer

        let publicKeyData = try exportPublicKey(publicKey)

        var tbsCert = DERBuilder.buildTBSCertificate(
            serialNumber: DERBuilder.randomSerial(),
            issuer: issuer,
            subject: subject,
            notBefore: now,
            notAfter: expiry,
            publicKeyData: publicKeyData,
            isCA: true,
            sanDNSNames: nil
        )

        let certDER = try signTBSCertificate(tbsCert: &tbsCert, privateKey: privateKey)

        guard let cert = SecCertificateCreateWithData(nil, certDER as CFData) else {
            throw CertificateError.certificateCreationFailed
        }

        try storeCertificate(cert, label: Self.caLabel)

        return (privateKey, cert)
    }

    private func loadCA() throws -> (key: SecKey, cert: SecCertificate) {
        let keyQuery: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Self.caKeyTag.data(using: .utf8)!,
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecReturnRef as String: true,
        ]
        var keyRef: CFTypeRef?
        let keyStatus = SecItemCopyMatching(keyQuery as CFDictionary, &keyRef)
        guard keyStatus == errSecSuccess, let key = keyRef else {
            throw CertificateError.keyLoadFailed
        }

        let certQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: Self.caLabel,
            kSecReturnRef as String: true,
        ]
        var certRef: CFTypeRef?
        let certStatus = SecItemCopyMatching(certQuery as CFDictionary, &certRef)
        guard certStatus == errSecSuccess, let cert = certRef else {
            throw CertificateError.certificateLoadFailed
        }

        // swiftlint:disable force_cast
        return (key as! SecKey, cert as! SecCertificate)
        // swiftlint:enable force_cast
    }

    // MARK: - Domain Certificates

    func certificateForDomain(_ domain: String) throws -> SecCertificate {
        let normalized = domain.lowercased().trimmingCharacters(in: .whitespaces)
        guard !normalized.isEmpty else { throw CertificateError.domainEmpty }
        guard let caKey = caPrivateKey, let _ = caCertificate else {
            throw CertificateError.caNotInitialized
        }

        if let cached = cachedDomainCerts[normalized] {
            return cached
        }

        if let stored = try? loadDomainCertificate(normalized) {
            cachedDomainCerts[normalized] = stored
            return stored
        }

        let cert = try generateDomainCertificate(domain: normalized, caKey: caKey)
        cachedDomainCerts[normalized] = cert
        return cert
    }

    private func generateDomainCertificate(domain: String, caKey: SecKey) throws -> SecCertificate {
        let domainTag = Self.domainKeyPrefix + domain
        let privateKey = try generateKeyPair(tag: domainTag)

        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw CertificateError.keyGenerationFailed(-1)
        }

        let now = Date()
        let expiry = Calendar.current.date(byAdding: .year, value: 1, to: now)!

        let issuer = DERBuilder.buildName(commonName: Self.caLabel, org: "Portify")
        let subject = DERBuilder.buildName(commonName: domain, org: "Portify Local")

        let publicKeyData = try exportPublicKey(publicKey)

        var tbsCert = DERBuilder.buildTBSCertificate(
            serialNumber: DERBuilder.randomSerial(),
            issuer: issuer,
            subject: subject,
            notBefore: now,
            notAfter: expiry,
            publicKeyData: publicKeyData,
            isCA: false,
            sanDNSNames: [domain]
        )

        let certDER = try signTBSCertificate(tbsCert: &tbsCert, privateKey: caKey)

        guard let cert = SecCertificateCreateWithData(nil, certDER as CFData) else {
            throw CertificateError.certificateCreationFailed
        }

        let label = Self.domainCertPrefix + domain
        try storeCertificate(cert, label: label)

        return cert
    }

    private func loadDomainCertificate(_ domain: String) throws -> SecCertificate {
        let label = Self.domainCertPrefix + domain
        let query: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: label,
            kSecReturnRef as String: true,
        ]
        var ref: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &ref)
        guard status == errSecSuccess, let cert = ref else {
            throw CertificateError.certificateLoadFailed
        }
        // swiftlint:disable:next force_cast
        return cert as! SecCertificate
    }

    // MARK: - Trust

    func isCATrusted() -> Bool {
        guard let cert = caCertificate else { return false }
        var trustSettings: CFArray?
        let status = SecTrustSettingsCopyTrustSettings(cert, .user, &trustSettings)
        return status == errSecSuccess
    }

    func trustInstructions() -> String {
        """
        To trust the Portify local CA certificate:

        1. Open Keychain Access.app
        2. In the "login" keychain, find "\(Self.caLabel)"
        3. Double-click it → expand "Trust"
        4. Set "Secure Sockets Layer (SSL)" to "Always Trust"
        5. Close the dialog and authenticate when prompted

        Or via Terminal:
          security add-trusted-cert -r trustRoot -k ~/Library/Keychains/login.keychain-db "\(Self.caLabel)"

        After trusting, HTTPS domains will show as secure in browsers.
        """
    }

    // MARK: - Info

    func hasCertificate(forDomain domain: String) -> Bool {
        let normalized = domain.lowercased().trimmingCharacters(in: .whitespaces)
        if cachedDomainCerts[normalized] != nil { return true }
        return (try? loadDomainCertificate(normalized)) != nil
    }

    func certificateExpiry(forDomain domain: String) -> Date? {
        guard let cert = try? certificateForDomain(domain) else { return nil }
        return extractExpiry(from: cert)
    }

    func caExpiry() -> Date? {
        guard let cert = caCertificate else { return nil }
        return extractExpiry(from: cert)
    }

    private func extractExpiry(from cert: SecCertificate) -> Date? {
        let certData = SecCertificateCopyData(cert) as Data
        return DERParser.extractNotAfter(from: certData)
    }

    // MARK: - Cleanup

    func removeAllCertificates() throws {
        let keyQuery: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Self.caKeyTag.data(using: .utf8)!,
        ]
        let keyStatus = SecItemDelete(keyQuery as CFDictionary)
        if keyStatus != errSecSuccess && keyStatus != errSecItemNotFound {
            throw CertificateError.keychainDeleteFailed(keyStatus)
        }

        let caQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: Self.caLabel,
        ]
        let caStatus = SecItemDelete(caQuery as CFDictionary)
        if caStatus != errSecSuccess && caStatus != errSecItemNotFound {
            throw CertificateError.keychainDeleteFailed(caStatus)
        }

        let domainCertQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
        ]
        var items: CFTypeRef?
        if SecItemCopyMatching(domainCertQuery as CFDictionary, &items) == errSecSuccess,
           let results = items as? [[String: Any]] {
            for item in results {
                if let label = item[kSecAttrLabel as String] as? String,
                   label.hasPrefix(Self.domainCertPrefix) {
                    let deleteQuery: [String: Any] = [
                        kSecClass as String: kSecClassCertificate,
                        kSecAttrLabel as String: label,
                    ]
                    SecItemDelete(deleteQuery as CFDictionary)
                }
            }
        }

        let domainKeyQuery: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnAttributes as String: true,
        ]
        if SecItemCopyMatching(domainKeyQuery as CFDictionary, &items) == errSecSuccess,
           let results = items as? [[String: Any]] {
            for item in results {
                if let tag = item[kSecAttrApplicationTag as String] as? Data,
                   let tagStr = String(data: tag, encoding: .utf8),
                   tagStr.hasPrefix(Self.domainKeyPrefix) {
                    let deleteQuery: [String: Any] = [
                        kSecClass as String: kSecClassKey,
                        kSecAttrApplicationTag as String: tag,
                    ]
                    SecItemDelete(deleteQuery as CFDictionary)
                }
            }
        }

        caPrivateKey = nil
        caCertificate = nil
        cachedDomainCerts.removeAll()
    }

    // MARK: - Key Helpers

    private func generateKeyPair(tag: String) throws -> SecKey {
        let tagData = tag.data(using: .utf8)!

        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: tagData,
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeySizeInBits as String: 2048,
            kSecPrivateKeyAttrs as String: [
                kSecAttrIsPermanent as String: true,
                kSecAttrApplicationTag as String: tagData,
            ] as [String: Any],
        ]

        var error: Unmanaged<CFError>?
        guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
            let status = (error?.takeRetainedValue() as? NSError)?.code ?? -1
            throw CertificateError.keyGenerationFailed(OSStatus(status))
        }
        return key
    }

    private func exportPublicKey(_ key: SecKey) throws -> Data {
        var error: Unmanaged<CFError>?
        guard let data = SecKeyCopyExternalRepresentation(key, &error) as Data? else {
            let status = (error?.takeRetainedValue() as? NSError)?.code ?? -1
            throw CertificateError.keyGenerationFailed(OSStatus(status))
        }
        return data
    }

    private func storeCertificate(_ cert: SecCertificate, label: String) throws {
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecAttrLabel as String: label,
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecValueRef as String: cert,
            kSecAttrLabel as String: label,
        ]
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw CertificateError.certificateStoreFailed(status)
        }
    }

    private func signTBSCertificate(tbsCert: inout Data, privateKey: SecKey) throws -> Data {
        let algorithm: SecKeyAlgorithm = .rsaSignatureMessagePKCS1v15SHA256

        guard SecKeyIsAlgorithmSupported(privateKey, .sign, algorithm) else {
            throw CertificateError.signingFailed(-50)
        }

        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(
            privateKey, algorithm, tbsCert as CFData, &error
        ) as Data? else {
            let status = (error?.takeRetainedValue() as? NSError)?.code ?? -1
            throw CertificateError.signingFailed(OSStatus(status))
        }

        var cert = Data()
        let signatureAlgorithm = DERBuilder.sha256WithRSAEncryptionSequence()
        let signatureBitString = DERBuilder.bitString(signature)

        let innerLength = tbsCert.count + signatureAlgorithm.count + signatureBitString.count
        cert.append(DERBuilder.tag(.sequence))
        cert.append(contentsOf: DERBuilder.lengthBytes(innerLength))
        cert.append(tbsCert)
        cert.append(signatureAlgorithm)
        cert.append(signatureBitString)

        return cert
    }
}

// MARK: - Minimal ASN.1 DER Builder

private enum DERTag: UInt8 {
    case integer = 0x02
    case bitString = 0x03
    case octetString = 0x04
    case null = 0x05
    case objectIdentifier = 0x06
    case utf8String = 0x0C
    case printableString = 0x13
    case utcTime = 0x17
    case generalizedTime = 0x18
    case sequence = 0x30
    case set = 0x31
    // Context-specific constructed
    case contextConstructed0 = 0xA0
    case contextConstructed3 = 0xA3
}

private enum DERBuilder {

    static func tag(_ t: DERTag) -> UInt8 { t.rawValue }

    static func lengthBytes(_ length: Int) -> [UInt8] {
        if length < 0x80 {
            return [UInt8(length)]
        } else if length <= 0xFF {
            return [0x81, UInt8(length)]
        } else if length <= 0xFFFF {
            return [0x82, UInt8(length >> 8), UInt8(length & 0xFF)]
        } else {
            return [0x83, UInt8(length >> 16), UInt8((length >> 8) & 0xFF), UInt8(length & 0xFF)]
        }
    }

    static func wrapSequence(_ contents: Data) -> Data {
        var result = Data()
        result.append(tag(.sequence))
        result.append(contentsOf: lengthBytes(contents.count))
        result.append(contents)
        return result
    }

    static func wrapSet(_ contents: Data) -> Data {
        var result = Data()
        result.append(tag(.set))
        result.append(contentsOf: lengthBytes(contents.count))
        result.append(contents)
        return result
    }

    static func wrapContextConstructed(_ tagByte: UInt8, _ contents: Data) -> Data {
        var result = Data()
        result.append(tagByte)
        result.append(contentsOf: lengthBytes(contents.count))
        result.append(contents)
        return result
    }

    static func integer(_ value: Int) -> Data {
        var result = Data()
        var bytes: [UInt8] = []
        var v = value
        if v == 0 {
            bytes = [0]
        } else {
            while v > 0 {
                bytes.insert(UInt8(v & 0xFF), at: 0)
                v >>= 8
            }
            if bytes[0] & 0x80 != 0 {
                bytes.insert(0, at: 0)
            }
        }
        result.append(tag(.integer))
        result.append(contentsOf: lengthBytes(bytes.count))
        result.append(contentsOf: bytes)
        return result
    }

    static func integerRaw(_ bytes: [UInt8]) -> Data {
        var padded = bytes
        if !padded.isEmpty && padded[0] & 0x80 != 0 {
            padded.insert(0, at: 0)
        }
        var result = Data()
        result.append(tag(.integer))
        result.append(contentsOf: lengthBytes(padded.count))
        result.append(contentsOf: padded)
        return result
    }

    static func null() -> Data {
        Data([tag(.null), 0x00])
    }

    static func objectIdentifier(_ oid: [UInt8]) -> Data {
        var result = Data()
        result.append(tag(.objectIdentifier))
        result.append(contentsOf: lengthBytes(oid.count))
        result.append(contentsOf: oid)
        return result
    }

    static func bitString(_ content: Data) -> Data {
        var result = Data()
        result.append(tag(.bitString))
        result.append(contentsOf: lengthBytes(content.count + 1))
        result.append(0x00) // unused bits
        result.append(content)
        return result
    }

    static func octetString(_ content: Data) -> Data {
        var result = Data()
        result.append(tag(.octetString))
        result.append(contentsOf: lengthBytes(content.count))
        result.append(content)
        return result
    }

    static func utf8String(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        var result = Data()
        result.append(tag(.utf8String))
        result.append(contentsOf: lengthBytes(bytes.count))
        result.append(bytes)
        return result
    }

    static func printableString(_ value: String) -> Data {
        let bytes = Data(value.utf8)
        var result = Data()
        result.append(tag(.printableString))
        result.append(contentsOf: lengthBytes(bytes.count))
        result.append(bytes)
        return result
    }

    static func utcTime(_ date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyMMddHHmmss'Z'"
        let str = formatter.string(from: date)
        let bytes = Data(str.utf8)
        var result = Data()
        result.append(tag(.utcTime))
        result.append(contentsOf: lengthBytes(bytes.count))
        result.append(bytes)
        return result
    }

    // OIDs
    static let oidCommonName: [UInt8] = [0x55, 0x04, 0x03]
    static let oidOrganization: [UInt8] = [0x55, 0x04, 0x0A]
    static let oidSHA256WithRSA: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x0B]
    static let oidRSAEncryption: [UInt8] = [0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]
    static let oidBasicConstraints: [UInt8] = [0x55, 0x1D, 0x13]
    static let oidSubjectAltName: [UInt8] = [0x55, 0x1D, 0x11]
    static let oidKeyUsage: [UInt8] = [0x55, 0x1D, 0x0F]

    static func sha256WithRSAEncryptionSequence() -> Data {
        let inner = objectIdentifier(oidSHA256WithRSA) + null()
        return wrapSequence(inner)
    }

    static func buildRDN(oid: [UInt8], value: String) -> Data {
        let atv = wrapSequence(objectIdentifier(oid) + utf8String(value))
        return wrapSet(atv)
    }

    static func buildName(commonName: String, org: String) -> Data {
        let cn = buildRDN(oid: oidCommonName, value: commonName)
        let o = buildRDN(oid: oidOrganization, value: org)
        return wrapSequence(o + cn)
    }

    static func buildValidity(notBefore: Date, notAfter: Date) -> Data {
        wrapSequence(utcTime(notBefore) + utcTime(notAfter))
    }

    static func buildSubjectPublicKeyInfo(rsaPublicKeyData: Data) -> Data {
        let algorithmID = wrapSequence(objectIdentifier(oidRSAEncryption) + null())
        let keyBits = bitString(rsaPublicKeyData)
        return wrapSequence(algorithmID + keyBits)
    }

    static func buildBasicConstraintsExtension(isCA: Bool) -> Data {
        let bcValue: Data
        if isCA {
            let trueBytes = Data([0x01, 0x01, 0xFF]) // BOOLEAN TRUE
            bcValue = wrapSequence(trueBytes)
        } else {
            bcValue = wrapSequence(Data())
        }
        let critical = Data([0x01, 0x01, 0xFF]) // BOOLEAN TRUE
        return wrapSequence(objectIdentifier(oidBasicConstraints) + critical + octetString(bcValue))
    }

    static func buildKeyUsageExtension(isCA: Bool) -> Data {
        let usageBits: UInt8
        if isCA {
            usageBits = 0x06 // keyCertSign | cRLSign
        } else {
            usageBits = 0xA0 // digitalSignature | keyEncipherment
        }
        let bitStringValue = Data([tag(.bitString), 0x04, 0x03, 0x02, usageBits, 0x00])
        let critical = Data([0x01, 0x01, 0xFF])
        return wrapSequence(objectIdentifier(oidKeyUsage) + critical + octetString(bitStringValue))
    }

    static func buildSANExtension(dnsNames: [String]) -> Data {
        var generalNames = Data()
        for name in dnsNames {
            let nameBytes = Data(name.utf8)
            // context tag [2] for dNSName
            generalNames.append(0x82)
            generalNames.append(contentsOf: lengthBytes(nameBytes.count))
            generalNames.append(nameBytes)
        }
        let sanValue = wrapSequence(generalNames)
        return wrapSequence(objectIdentifier(oidSubjectAltName) + octetString(sanValue))
    }

    static func randomSerial() -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        bytes[0] &= 0x7F // ensure positive
        if bytes[0] == 0 { bytes[0] = 0x01 }
        return bytes
    }

    static func buildTBSCertificate(
        serialNumber: [UInt8],
        issuer: Data,
        subject: Data,
        notBefore: Date,
        notAfter: Date,
        publicKeyData: Data,
        isCA: Bool,
        sanDNSNames: [String]?
    ) -> Data {
        var tbs = Data()

        // Version: v3 (value 2)
        let versionInt = integer(2)
        tbs.append(contentsOf: wrapContextConstructed(DERTag.contextConstructed0.rawValue, versionInt))

        // Serial number
        tbs.append(integerRaw(serialNumber))

        // Signature algorithm
        tbs.append(sha256WithRSAEncryptionSequence())

        // Issuer
        tbs.append(issuer)

        // Validity
        tbs.append(buildValidity(notBefore: notBefore, notAfter: notAfter))

        // Subject
        tbs.append(subject)

        // Subject public key info
        tbs.append(buildSubjectPublicKeyInfo(rsaPublicKeyData: publicKeyData))

        // Extensions (v3)
        var extensions = Data()
        extensions.append(buildBasicConstraintsExtension(isCA: isCA))
        extensions.append(buildKeyUsageExtension(isCA: isCA))
        if let names = sanDNSNames, !names.isEmpty {
            extensions.append(buildSANExtension(dnsNames: names))
        }
        let extSeq = wrapSequence(extensions)
        tbs.append(contentsOf: wrapContextConstructed(DERTag.contextConstructed3.rawValue, extSeq))

        return wrapSequence(tbs)
    }
}

// MARK: - Minimal DER Parser (for expiry extraction)

private enum DERParser {
    static func extractNotAfter(from certData: Data) -> Date? {
        let bytes = [UInt8](certData)
        guard let (_, contentStart, _) = readTLV(bytes, offset: 0) else { return nil }
        // TBSCertificate is first element
        guard let (_, tbsStart, _) = readTLV(bytes, offset: contentStart) else { return nil }
        // Walk TBS fields: version[0], serial, sigAlg, issuer, validity
        var pos = tbsStart
        // Version (context [0])
        if pos < bytes.count && bytes[pos] == 0xA0 {
            guard let (_, _, len) = readTLV(bytes, offset: pos) else { return nil }
            pos = skipTLV(bytes, offset: pos) ?? (pos + 2 + len)
        }
        // Serial
        guard let serialEnd = skipTLV(bytes, offset: pos) else { return nil }
        pos = serialEnd
        // Signature algorithm
        guard let sigEnd = skipTLV(bytes, offset: pos) else { return nil }
        pos = sigEnd
        // Issuer
        guard let issuerEnd = skipTLV(bytes, offset: pos) else { return nil }
        pos = issuerEnd
        // Validity SEQUENCE: { notBefore, notAfter }
        guard let (_, valStart, _) = readTLV(bytes, offset: pos) else { return nil }
        // notBefore
        guard let notBeforeEnd = skipTLV(bytes, offset: valStart) else { return nil }
        // notAfter
        guard let (tag, naStart, naLen) = readTLV(bytes, offset: notBeforeEnd) else { return nil }
        let timeTag = tag
        let timeBytes = Array(bytes[naStart..<naStart + naLen])
        guard let timeStr = String(bytes: timeBytes, encoding: .utf8) else { return nil }
        return parseASN1Time(timeStr, tag: timeTag)
    }

    private static func readTLV(_ bytes: [UInt8], offset: Int) -> (tag: UInt8, contentStart: Int, contentLength: Int)? {
        guard offset < bytes.count else { return nil }
        let t = bytes[offset]
        var pos = offset + 1
        guard pos < bytes.count else { return nil }

        var length = 0
        let firstLen = bytes[pos]
        pos += 1

        if firstLen < 0x80 {
            length = Int(firstLen)
        } else {
            let numBytes = Int(firstLen & 0x7F)
            guard pos + numBytes <= bytes.count else { return nil }
            for i in 0..<numBytes {
                length = (length << 8) | Int(bytes[pos + i])
            }
            pos += numBytes
        }

        return (t, pos, length)
    }

    private static func skipTLV(_ bytes: [UInt8], offset: Int) -> Int? {
        guard let (_, contentStart, contentLength) = readTLV(bytes, offset: offset) else { return nil }
        return contentStart + contentLength
    }

    private static func parseASN1Time(_ str: String, tag: UInt8) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        if tag == DERTag.utcTime.rawValue {
            formatter.dateFormat = "yyMMddHHmmss'Z'"
        } else {
            formatter.dateFormat = "yyyyMMddHHmmss'Z'"
        }
        return formatter.date(from: str)
    }
}
