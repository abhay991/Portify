import Foundation
import Network
import Security

/// Adds Portify's authority to the user's trusted certificates, and checks that HTTPS really works.
enum CertificateTrust {
    enum CheckResult: Sendable {
        case working, untrusted, unreachable
    }

    // MARK: - Trust

    /// macOS asks for the user's password. Trusts the authority for websites only.
    static func trust(_ authority: LocalCertificates.Authority) async -> Bool {
        await inBackground {
            let certificate = authority.certificate
            // Browsers look for the certificate in the keychain. Only the certificate goes there, not its key.
            let added = SecItemAdd([kSecClass: kSecClassCertificate, kSecValueRef: certificate] as CFDictionary, nil)
            guard added == errSecSuccess || added == errSecDuplicateItem else { return false }

            let settings: [String: Any] = [
                kSecTrustSettingsPolicy: SecPolicyCreateSSL(true, nil),
                kSecTrustSettingsResult: SecTrustSettingsResult.trustRoot.rawValue,
            ]
            guard SecTrustSettingsSetTrustSettings(certificate, .user, settings as CFDictionary) == errSecSuccess else {
                deleteFromKeychain(certificate)
                return false
            }
            return true
        }
    }

    /// Removes every Portify authority except `kept`, including any left behind by lost files.
    static func removeTrust(except kept: LocalCertificates.Authority? = nil) async -> Bool {
        await inBackground {
            let keptData = kept.map { SecCertificateCopyData($0.certificate) as Data }
            var succeeded = true
            for certificate in trustedAuthorities() where SecCertificateCopyData(certificate) as Data != keptData {
                if SecTrustSettingsRemoveTrustSettings(certificate, .user) == errSecSuccess {
                    deleteFromKeychain(certificate)
                } else {
                    succeeded = false
                }
            }
            return succeeded
        }
    }

    private static func trustedAuthorities() -> [SecCertificate] {
        var certificates: CFArray?
        guard SecTrustSettingsCopyCertificates(.user, &certificates) == errSecSuccess else { return [] }
        return (certificates as? [SecCertificate] ?? []).filter {
            (SecCertificateCopySubjectSummary($0) as String?)?.hasPrefix(LocalCertificates.authorityName + " ") == true
        }
    }

    private static func deleteFromKeychain(_ certificate: SecCertificate) {
        let status = SecItemDelete([
            kSecClass: kSecClassCertificate, kSecMatchItemList: [certificate],
        ] as CFDictionary)
        if status != errSecSuccess { print("Failed to delete Portify's certificate from the keychain: \(status)") }
    }

    private static func inBackground(_ work: @escaping @Sendable () -> Bool) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async { continuation.resume(returning: work()) }
        }
    }

    // MARK: - Check

    /// Connects the way a browser does, using the Mac's own list of trusted certificates.
    static func check(port: UInt16) async -> CheckResult {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_tls_server_name(tls.securityProtocolOptions, LocalCertificates.checkDomain)
        // A resumed connection would skip the trust check.
        sec_protocol_options_set_tls_resumption_enabled(tls.securityProtocolOptions, false)
        let connection = NWConnection(
            host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: NWParameters(tls: tls)
        )
        let queue = DispatchQueue(label: "com.portify.https-check")
        return await withCheckedContinuation { continuation in
            var isFinished = false // Only used on `queue`.
            let finish: (CheckResult) -> Void = { result in
                guard !isFinished else { return }
                isFinished = true
                connection.stateUpdateHandler = nil
                connection.cancel()
                continuation.resume(returning: result)
            }
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: finish(.working)
                case .waiting(.tls), .failed(.tls): finish(.untrusted)
                case .waiting, .failed, .cancelled: finish(.unreachable)
                default: break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + 3) { finish(.unreachable) }
        }
    }
}
