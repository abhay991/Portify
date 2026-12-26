import Foundation

/// Works out which ports have just started, ignoring quick restarts such as a dev server reloading.
struct ServerStartTracker {
    /// How long a port must have been quiet before coming back counts as a new start.
    static let restartGrace: TimeInterval = 30

    private var lastSeen: [Int: Date]?

    /// Returns the ports that started since the last update. The first update only records
    /// what is already running, so opening Portify doesn't announce everything at once.
    mutating func update(running: Set<Int>, at now: Date = Date()) -> Set<Int> {
        guard var seen = lastSeen else {
            lastSeen = Dictionary(uniqueKeysWithValues: running.map { ($0, now) })
            return []
        }
        let started = running.filter { port in
            guard let last = seen[port] else { return true }
            return now.timeIntervalSince(last) > Self.restartGrace
        }
        for port in running { seen[port] = now }
        lastSeen = seen
        return started
    }

    /// Records a port as running without announcing it, for a project the user has just added or edited.
    mutating func markSeen(_ port: Int, at now: Date = Date()) {
        lastSeen?[port] = now
    }
}
