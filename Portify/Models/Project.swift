import Foundation

struct Project: Identifiable, Codable, Sendable, Hashable {
    var id: UUID
    var name: String
    var domain: String
    var host: String
    var port: Int
    var protocolType: String
    var description: String?
    var isEnabled: Bool
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        domain: String,
        host: String = "127.0.0.1",
        port: Int,
        protocolType: String = "http",
        description: String? = nil,
        isEnabled: Bool = true,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.domain = domain
        self.host = host
        self.port = port
        self.protocolType = protocolType
        self.description = description
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }

    var fullURL: String {
        "\(protocolType)://\(domain)"
    }

    var url: String {
        fullURL
    }

    var destinationURL: String {
        "\(protocolType)://\(host):\(port)"
    }

    enum ValidationError: LocalizedError, Sendable {
        case nameEmpty
        case domainEmpty
        case domainInvalid
        case portOutOfRange
        case invalidProtocol
        case hostEmpty

        var errorDescription: String? {
            switch self {
            case .nameEmpty: "Project name cannot be empty"
            case .domainEmpty: "Domain cannot be empty"
            case .domainInvalid: "Domain must use a local ending such as .localhost or .test, not a real website's"
            case .portOutOfRange: "Port must be between 1 and 65535"
            case .invalidProtocol: "Protocol must be http or https"
            case .hostEmpty: "Host cannot be empty"
            }
        }
    }

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ValidationError.nameEmpty
        }
        guard !domain.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ValidationError.domainEmpty
        }
        let lowered = domain.lowercased()
        guard DomainExtension.matching(lowered) != nil || lowered == "localhost" else {
            throw ValidationError.domainInvalid
        }
        guard (1...65535).contains(port) else {
            throw ValidationError.portOutOfRange
        }
        guard protocolType == "http" || protocolType == "https" else {
            throw ValidationError.invalidProtocol
        }
        guard !host.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw ValidationError.hostEmpty
        }
    }
}
