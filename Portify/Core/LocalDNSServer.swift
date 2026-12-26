import Foundation
import Network

/// Answers DNS queries for Portify's non-`.localhost` domain endings with 127.0.0.1.
/// macOS only sends queries here for endings that have a file in `/etc/resolver`.
final class LocalDNSServer: Sendable {
    static let port: UInt16 = 53535

    private let listener: NWListener

    init() throws {
        let parameters = NWParameters.udp
        parameters.requiredLocalEndpoint = .hostPort(
            host: "127.0.0.1",
            port: NWEndpoint.Port(rawValue: Self.port)!
        )
        parameters.acceptLocalOnly = true
        listener = try NWListener(using: parameters)
    }

    func start() {
        listener.newConnectionHandler = { connection in
            connection.start(queue: .global(qos: .userInitiated))
            connection.receiveMessage { data, _, _, _ in
                guard let data, let response = Self.response(to: data) else {
                    connection.cancel()
                    return
                }
                connection.send(content: response, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            }
        }
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state {
                print("Local DNS server failed: \(error)")
            }
        }
        listener.start(queue: .global(qos: .userInitiated))
    }

    /// Builds the reply to a single-question query, or nil if the packet isn't one.
    static func response(to query: Data) -> Data? {
        let bytes = [UInt8](query)
        guard bytes.count >= 12,
              bytes[2] & 0x80 == 0,
              bytes[4] == 0, bytes[5] == 1 else { return nil }

        var labels: [String] = []
        var index = 12
        while true {
            guard index < bytes.count else { return nil }
            let length = Int(bytes[index])
            index += 1
            if length == 0 { break }
            guard length <= 63, index + length <= bytes.count else { return nil }
            labels.append(String(decoding: bytes[index..<index + length], as: UTF8.self))
            index += length
        }
        guard index + 4 <= bytes.count else { return nil }

        let type = UInt16(bytes[index]) << 8 | UInt16(bytes[index + 1])
        let name = labels.joined(separator: ".").lowercased()
        let isOurs = DomainExtension.matching(name)?.requiresSetup == true
        let hasAnswer = isOurs && type == 1

        // Authoritative reply; REFUSED (5) for names Portify doesn't handle.
        var reply: [UInt8] = [bytes[0], bytes[1], 0x84 | (bytes[2] & 0x01), isOurs ? 0 : 5]
        reply += [0, 1, 0, hasAnswer ? 1 : 0, 0, 0, 0, 0]
        reply += bytes[12..<index + 4]
        if hasAnswer {
            // Pointer to the question name, type A, class IN, TTL 60, 127.0.0.1
            reply += [0xC0, 0x0C, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 127, 0, 0, 1]
        }
        return Data(reply)
    }
}
