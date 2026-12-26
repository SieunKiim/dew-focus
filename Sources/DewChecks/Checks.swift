import DewCore
import SQLite3
import Foundation

private func check(_ passed: Bool, line: UInt = #line) {
    precondition(passed, "Failed at line \(line)")
}

@main enum Checks {
    static func main() async throws {
        try await filterAndDeduplicate()
        try await changesAndRestarts()
        try await hiddenAndVisibleDeliveries()
        try await interruptedRead()
        try await failuresDoNotCreateFilesOrSilentlyPass()
        print("DewChecks passed — filtering, deduplication, baselines, hidden deliveries, recovery, schema and read-only access")
    }
}

private final class Fixture {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    var db: OpaquePointer?
    init() throws {
        check(sqlite3_open(url.path, &db) == SQLITE_OK)
        try exec("""
            PRAGMA journal_mode=WAL;
            CREATE TABLE app(app_id INTEGER PRIMARY KEY, identifier TEXT);
            CREATE TABLE record(app_id INTEGER, delivered_date REAL, presented INTEGER);
            INSERT INTO app VALUES (1,'first'), (2,'second');
            INSERT INTO record VALUES (1,10,1), (2,11,0);
            """)
    }
    func exec(_ sql: String) throws {
        check(sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK)
    }
    deinit {
        sqlite3_close(db)
        try? FileManager.default.removeItem(at: url)
    }
}

func filterAndDeduplicate() async throws {
    let fixture = try Fixture()
    let feed = NotificationFeed(url: fixture.url)
    check(try await feed.poll(["first"]).isEmpty)
    try fixture.exec("INSERT INTO record VALUES (2,12,1)")
    check(try await feed.poll(["first"]).isEmpty)
    try fixture.exec("INSERT INTO record VALUES (1,13,0), (1,13,0)")
    let found = try await feed.poll(["first"])
    check(found.count == 2)
    check(found.allSatisfy { $0.app == "first" })
    check(try await feed.poll(["first"]).isEmpty)
    try fixture.exec("DELETE FROM record")
    check(try await feed.poll(["first"]).isEmpty)
}

func changesAndRestarts() async throws {
    let fixture = try Fixture()
    let feed = NotificationFeed(url: fixture.url)
    _ = try await feed.poll(["first"])
    try fixture.exec("UPDATE record SET delivered_date=20 WHERE app_id=1")
    let updates = try await feed.poll(["first", "second"])
    check(updates.map(\.app) == ["first"])
    _ = try await feed.poll(["second"])
    try fixture.exec("INSERT INTO record VALUES (1,25,0)")
    check(try await feed.poll(["first", "second"]).isEmpty)
    check(try await NotificationFeed(url: fixture.url).poll(["first"]).isEmpty)
}

func failuresDoNotCreateFilesOrSilentlyPass() async throws {
    let fixture = try Fixture()
    try fixture.exec("DROP TABLE record")
    let feed = NotificationFeed(url: fixture.url)
    do { _ = try await feed.poll(["first"]); check(false) } catch FeedError.schema {}
    let missing = fixture.url.appendingPathExtension("missing")
    let unavailable = NotificationFeed(url: missing)
    do { _ = try await unavailable.poll(["first"]); check(false) } catch FeedError.access {}
    check(!FileManager.default.fileExists(atPath: missing.path))
}

func hiddenAndVisibleDeliveries() async throws {
    let fixture = try Fixture()
    let feed = NotificationFeed(url: fixture.url)
    let selected: Set<String> = ["first", "second"]
    _ = try await feed.poll(selected)
    try fixture.exec("BEGIN; INSERT INTO record VALUES (1,14,0), (2,15,1)")
    check(try await feed.poll(selected).isEmpty)
    try fixture.exec("COMMIT")
    let events = try await feed.poll(selected)
    check(Set(events.map(\.app)) == selected)
    try fixture.exec("UPDATE record SET presented = 1")
    check(try await feed.poll(selected).isEmpty)
    _ = try await feed.poll([])
    try fixture.exec("INSERT INTO record VALUES (1,15,0)")
    check(try await feed.poll(selected).isEmpty)
}

func interruptedRead() async throws {
    let fixture = try Fixture()
    let feed = NotificationFeed(url: fixture.url)
    _ = try await feed.poll(["first"])
    try fixture.exec("ALTER TABLE record RENAME TO unavailable")
    do { _ = try await feed.poll(["first"]); check(false) } catch FeedError.schema {}
    try fixture.exec("ALTER TABLE unavailable RENAME TO record; INSERT INTO record VALUES (1,14,0)")
    check(try await feed.poll(["first"]).count == 1)
}
