import Foundation

/// macOS 26 reports the app ID and Focus decision separately from notification content.
/// The log format is undocumented. Never broaden the predicate on unsupported systems.
public struct NotificationSignal: Decodable {
    private static let prefix = "Notifying PowerLog of Focus interruption suppression event: bundleIdentifier="
    private let eventMessage: String

    public static func predicate(for selection: Set<String>) -> String? {
        let filters = selection.sorted().compactMap { id -> String? in
            guard !id.isEmpty, id.utf8.count <= 255,
                  id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0)
                      || (97...122).contains($0) || [45, 46, 95].contains($0) }) else { return nil }
            return "eventMessage BEGINSWITH \"\(prefix)\(id) suppression=\""
        }
        guard !filters.isEmpty else { return nil }
        let filter = filters.joined(separator: " OR ")
        guard filter.utf8.count < 65536 else { return nil }
        return "process == \"donotdisturbd\" AND category == \"Metrics\" AND (\(filter))"
    }

    public static func app(in line: String, selected: Set<String>) -> String? {
        guard let event = try? JSONDecoder().decode(Self.self, from: Data(line.utf8)),
              event.eventMessage.hasPrefix(prefix) else { return nil }
        let pieces = event.eventMessage.dropFirst(prefix.count).components(separatedBy: " suppression=")
        guard pieces.count == 2, selected.contains(pieces[0]), Int(pieces[1]) != nil else { return nil }
        return pieces[0]
    }
}

/// Pair one signal with one database row, including when several arrive in one poll.
public struct DeliveryPairs {
    private struct Pending {
        let app: String
        let viaLog: Bool
        let time: TimeInterval
    }
    private var pending: [Pending] = []
    public init() {}

    public mutating func isNew(_ app: String, viaLog: Bool, now: TimeInterval) -> Bool {
        pending.removeAll { now - $0.time > 2.2 }
        if let i = pending.firstIndex(where: { $0.app == app && $0.viaLog != viaLog }) {
            pending.remove(at: i)
            return false
        }
        pending.append(Pending(app: app, viaLog: viaLog, time: now))
        return true
    }
}
