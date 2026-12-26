import Foundation

/// A domain ending such as `.localhost`: either built in, or a custom one the user added.
struct DomainExtension: RawRepresentable, Codable, Sendable, Hashable, Identifiable {
    let rawValue: String

    var id: String { rawValue }

    /// Only accepts built-in endings and valid custom ones. The value ends up in a script
    /// that runs as administrator, so nothing else may get through.
    init?(rawValue: String) {
        if Self.builtIn.contains(where: { $0.rawValue == rawValue }) {
            self.rawValue = rawValue
        } else if case .success(let custom) = Self.custom(rawValue), custom.rawValue == rawValue {
            self = custom
        } else {
            return nil
        }
    }

    private init(known rawValue: String) {
        self.rawValue = rawValue
    }

    // MARK: - Built In

    static let localhost = Self(known: ".localhost")
    static let devLocalhost = Self(known: ".dev.localhost")
    static let appLocalhost = Self(known: ".app.localhost")
    static let apiLocalhost = Self(known: ".api.localhost")
    static let test = Self(known: ".test")
    static let `internal` = Self(known: ".internal")
    static let lan = Self(known: ".lan")
    static let homeArpa = Self(known: ".home.arpa")

    static let builtIn = [
        localhost, devLocalhost, appLocalhost, apiLocalhost,
        test, `internal`, lan, homeArpa,
    ]
    static let ready = builtIn.filter { !$0.requiresSetup }
    static let needingSetup = builtIn.filter(\.requiresSetup)

    // MARK: - Custom

    enum CustomError: LocalizedError, Equatable {
        case invalidFormat
        case realWebsiteEnding(String)
        case reserved(String)

        var errorDescription: String? {
            switch self {
            case .invalidFormat:
                "Use one word of 2 to 63 letters, numbers or hyphens, starting with a letter."
            case .realWebsiteEnding(let ending):
                "\(ending) is used by real websites, so they would stop loading on this Mac."
            case .reserved(let ending):
                "macOS uses \(ending) itself. Choose another ending."
            }
        }
    }

    /// Accepts `loc` or `.loc`.
    static func custom(_ input: String) -> Result<DomainExtension, CustomError> {
        var label = input.trimmingCharacters(in: .whitespaces).lowercased()
        if label.hasPrefix(".") { label.removeFirst() }

        guard label.range(of: "^[a-z][a-z0-9-]{0,61}[a-z0-9]$", options: .regularExpression) != nil else {
            return .failure(.invalidFormat)
        }
        if ["local", "localhost", "onion"].contains(label) {
            return .failure(.reserved("." + label))
        }
        // Two-letter endings are set aside for countries, including ones not in use yet.
        if label.count == 2 || PublicTLDs.all.contains(label) {
            return .failure(.realWebsiteEnding("." + label))
        }
        return .success(Self(known: "." + label))
    }

    // MARK: - Properties

    var isBuiltIn: Bool { Self.builtIn.contains(self) }

    /// Browsers send anything under `.localhost` to this Mac. Other endings need a resolver file.
    var requiresSetup: Bool { !rawValue.hasSuffix(".localhost") }

    var resolverPath: String { "/etc/resolver/\(rawValue.dropFirst())" }

    var detail: String {
        switch self {
        case .test:
            "Reserved for testing, so it never clashes with a real website."
        case .internal, .lan, .homeArpa:
            "Sends every \(rawValue) address to this Mac. Avoid it if your work or home network uses \(rawValue)."
        default:
            requiresSetup
                ? "Your own ending. Every \(rawValue) address goes to this Mac."
                : "Works in browsers with no extra setup."
        }
    }

    /// The most specific ending that matches, so `a.dev.localhost` gives `.dev.localhost`.
    static func matching(_ domain: String) -> DomainExtension? {
        let lowered = domain.lowercased()
        let known = builtIn
            .filter { lowered.hasSuffix($0.rawValue) && lowered.count > $0.rawValue.count }
            .max { $0.rawValue.count < $1.rawValue.count }
        if let known { return known }

        guard let dot = lowered.lastIndex(of: "."), dot != lowered.startIndex else { return nil }
        return DomainExtension(rawValue: String(lowered[dot...]))
    }
}
