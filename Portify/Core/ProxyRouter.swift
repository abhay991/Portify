import Foundation

struct ProxyRoute: Sendable, Equatable {
    let host: String
    let port: UInt16
}

actor ProxyRouter {
    private var routes: [String: ProxyRoute] = [:]
    private var proxyPort: UInt16 = 80

    func setProxyPort(_ port: UInt16) {
        proxyPort = port
    }

    func addRoute(domain: String, host: String, port: UInt16) throws {
        let normalizedDomain = normalizeDomain(domain)
        if isProxyLoop(host: host, port: port) {
            throw ProxyRouterError.proxyLoop(domain: normalizedDomain)
        }
        routes[normalizedDomain] = ProxyRoute(host: host, port: port)
    }

    func removeRoute(domain: String) {
        let normalizedDomain = normalizeDomain(domain)
        routes.removeValue(forKey: normalizedDomain)
    }

    func updateRoutes(_ newRoutes: [String: ProxyRoute]) throws {
        var validated: [String: ProxyRoute] = [:]
        for (domain, route) in newRoutes {
            let normalizedDomain = normalizeDomain(domain)
            if isProxyLoop(host: route.host, port: route.port) {
                throw ProxyRouterError.proxyLoop(domain: normalizedDomain)
            }
            validated[normalizedDomain] = route
        }
        routes = validated
    }

    func lookupRoute(for hostHeader: String) -> ProxyRoute? {
        let domain = normalizeDomain(stripPort(from: hostHeader))
        return routes[domain]
    }

    func allRoutes() -> [String: ProxyRoute] {
        routes
    }

    private func normalizeDomain(_ domain: String) -> String {
        domain.lowercased().trimmingCharacters(in: .whitespaces)
    }

    private func stripPort(from hostHeader: String) -> String {
        if let colonRange = hostHeader.range(of: ":", options: .backwards) {
            let afterColon = hostHeader[colonRange.upperBound...]
            if afterColon.allSatisfy(\.isNumber) {
                return String(hostHeader[..<colonRange.lowerBound])
            }
        }
        return hostHeader
    }

    private func isProxyLoop(host: String, port: UInt16) -> Bool {
        guard port == proxyPort else { return false }
        let loopbackAddresses: Set<String> = ["127.0.0.1", "localhost", "::1"]
        return loopbackAddresses.contains(host.lowercased())
    }
}

enum ProxyRouterError: Error, LocalizedError, Sendable {
    case proxyLoop(domain: String)
    case unknownDomain(String)

    var errorDescription: String? {
        switch self {
        case .proxyLoop(let domain):
            "Route for '\(domain)' would create a proxy loop"
        case .unknownDomain(let domain):
            "No route configured for '\(domain)'"
        }
    }
}
