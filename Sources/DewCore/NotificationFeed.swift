import Foundation
import SQLite3

public enum FeedError: Error, Equatable {
    case access, busy, schema
}

public struct Delivery: Hashable, Sendable {
    public let app: String
    let row: Int64
    let date: Double
}

/// An experimental reader for the local, undocumented usernoted schema.
/// Only metadata for selected apps is kept, for the duration of the session.
public actor NotificationFeed {
    public static let systemURL = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Group Containers/group.com.apple.usernoted/db2/db")
    private let url: URL
    private var previous = Set<Delivery>()
    private var watching = Set<String>()

    public init(url: URL = systemURL) { self.url = url }

    // Newly enabled apps start with a baseline. Failed reads never reset it.
    public func poll(_ apps: Set<String>) throws -> Set<Delivery> {
        let current = try snapshot(apps)
        defer {
            previous = current
            watching = apps
        }
        return current.subtracting(previous).filter { watching.contains($0.app) }
    }

    // Only requested by the picker. A source ID alone does not prove iPhone origin.
    public func sourceIDs() throws -> [String] {
        var ids = [String]()
        try query("""
            SELECT a.identifier FROM record AS r JOIN app AS a ON r.app_id = a.app_id
            WHERE a.identifier <> '' GROUP BY a.identifier ORDER BY MAX(r.rowid) DESC
            """, bindings: []) { _, id in ids.append(id) }
        return ids
    }

    private func snapshot(_ apps: Set<String>) throws -> Set<Delivery> {
        guard !apps.isEmpty else { return [] }
        let placeholders = Array(repeating: "?", count: apps.count).joined(separator: ",")
        let sql = """
            SELECT a.identifier, r.rowid, r.delivered_date
            FROM record AS r JOIN app AS a ON r.app_id = a.app_id
            WHERE a.identifier IN (\(placeholders))
            """
        var rows = Set<Delivery>()
        try query(sql, bindings: Array(apps)) { stmt, id in
            rows.insert(Delivery(app: id, row: sqlite3_column_int64(stmt, 1),
                                 date: sqlite3_column_double(stmt, 2)))
        }
        return rows
    }

    private func query(_ sql: String, bindings: [String], row: (OpaquePointer, String) -> Void) throws {
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY, nil)
        defer { sqlite3_close(handle) }
        guard result == SQLITE_OK, let db = handle else { throw FeedError.access }
        sqlite3_busy_timeout(db, 150)
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        func check(_ code: Int32) throws {
            switch code {
            case SQLITE_OK: break
            case SQLITE_BUSY, SQLITE_LOCKED: throw FeedError.busy
            case SQLITE_AUTH, SQLITE_PERM, SQLITE_CANTOPEN, SQLITE_READONLY, SQLITE_IOERR:
                throw FeedError.access
            default: throw FeedError.schema
            }
        }
        try check(sqlite3_prepare_v2(db, sql, -1, &stmt, nil))
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        guard let stmt else { throw FeedError.schema }
        for (index, id) in bindings.enumerated() {
            try check(sqlite3_bind_text(stmt, Int32(index + 1), id, -1, transient))
        }
        while true {
            let step = sqlite3_step(stmt)
            if step == SQLITE_DONE { return }
            guard step == SQLITE_ROW else { try check(step); throw FeedError.schema }
            guard let name = sqlite3_column_text(stmt, 0) else { continue }
            row(stmt, String(cString: name))
        }
    }
}
