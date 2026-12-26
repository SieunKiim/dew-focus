import DewCore
import SQLite3
import Foundation

private func check(_ passed: Bool, line: UInt = #line) {
    precondition(passed, "Failed at line \(line)")
}

@main enum Checks {
    static func main() async throws {
        try await filterAndDeduplicate()
        try await forwardedApps()
        checkSignals()
        try await checkConcurrentLogReaders()
        try await changesAndRestarts()
        try await hiddenAndVisibleDeliveries()
        try await interruptedRead()
        try await failuresDoNotCreateFilesOrSilentlyPass()
        print("DewChecks passed — filtering, deduplication, baselines, hidden deliveries, recovery, schema and read-only access")
    }
}

@MainActor
private func checkConcurrentLogReaders() async throws {
    let banner = Pipe()
    let signal = Pipe()
    var banners = [String]()
    var apps = [String]()
    let idle = Task { await readLogLines(from: banner) { banners.append($0) } }
    try await Task.sleep(for: .milliseconds(100))
    let active = Task {
        await readLogLines(from: signal) { line in
            if let app = NotificationSignal.app(in: line, selected: ["com.burbn.instagram"]) {
                apps.append(app)
            }
        }
    }
    let event = #"{"eventMessage":"Notifying PowerLog of Focus interruption suppression event: bundleIdentifier=com.burbn.instagram suppression=2"}"#
    let bytes = Data((event + "\n").utf8)
    try signal.fileHandleForWriting.write(contentsOf: bytes.prefix(32))
    try await Task.sleep(for: .milliseconds(20))
    try signal.fileHandleForWriting.write(contentsOf: bytes.dropFirst(32))
    for _ in 0..<100 where apps.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
    check(apps == ["com.burbn.instagram"] && banners.isEmpty)
    try banner.fileHandleForWriting.write(contentsOf: Data("one\ntwo\n".utf8))
    for _ in 0..<100 where banners.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
    check(banners == ["one", "two"])
    idle.cancel()
    await idle.value
    try banner.fileHandleForWriting.close()
    try signal.fileHandleForWriting.close()
    await active.value
    print("Independent banner and signal readers passed, including suppression=2 and cancellation")
}

func checkSignals() {
    let selected: Set<String> = ["com.burbn.instagram"]
    let sample = #"{"eventMessage":"Notifying PowerLog of Focus interruption suppression event: bundleIdentifier=com.burbn.instagram suppression=0"}"#
    check(NotificationSignal.app(in: sample, selected: selected) == "com.burbn.instagram")
    check(NotificationSignal.app(in: sample, selected: ["com.apple.ScreenContinuity"]) == nil)
    check(NotificationSignal.app(in: sample.replacingOccurrences(of: "=0", with: "=1"), selected: selected) != nil)
    check(NotificationSignal.app(in: "invalid", selected: selected) == nil)
    check(NotificationSignal.predicate(for: []) == nil)
    check(NotificationSignal.predicate(for: ["a\" OR TRUEPREDICATE"]) == nil)
    check(NotificationSignal.predicate(for: selected)?.contains("com.burbn.instagram suppression=") == true)
    var pairs = DeliveryPairs()
    check(pairs.isNew("A", viaLog: true, now: 1))
    check(pairs.isNew("B", viaLog: false, now: 1))
    check(!pairs.isNew("B", viaLog: true, now: 1.1))
    check(pairs.isNew("A", viaLog: true, now: 1.3))
    check(!pairs.isNew("A", viaLog: false, now: 1.4))
    check(!pairs.isNew("A", viaLog: false, now: 1.4))
    check(pairs.isNew("A", viaLog: false, now: 1.5))
    check(pairs.isNew("A", viaLog: true, now: 4))
    print("Notification signals passed: scope, filtering and cross-source pairing")
}

func forwardedApps() async throws {
    let fixture = try Fixture()
    let feed = NotificationFeed(url: fixture.url)
    let instagram = "com.burbn.instagram"
    let mirroring = "com.apple.ScreenContinuity"
    try fixture.exec("""
        INSERT INTO app VALUES (3,'com.burbn.instagram'), (4,'com.apple.ScreenContinuity');
        INSERT INTO record VALUES (3,21,1), (3,22,0);
        """)
    check(try await feed.sourceIDs() == [instagram, "second", "first"])
    check(try await feed.poll([mirroring]).isEmpty)
    try fixture.exec("INSERT INTO record VALUES (3,23,1)")
    check(try await feed.poll([mirroring]).isEmpty)
    check(try await feed.poll([instagram]).isEmpty)
    _ = try await feed.sourceIDs()
    try fixture.exec("INSERT INTO record VALUES (4,24,1), (3,25,0), (2,26,0)")
    check(try await feed.poll([instagram]).map(\.app) == [instagram])
    check(try await feed.poll([instagram]).isEmpty)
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
