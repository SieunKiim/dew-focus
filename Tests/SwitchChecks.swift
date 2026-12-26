import AppKit
import SQLite3

@main @MainActor
struct SwitchChecks {
    static func settle(_ session: Session) async throws {
        for _ in 0..<100 where session.busy {
            try await Task.sleep(for: .milliseconds(20))
        }
        precondition(!session.busy)
    }

    static func checkPicker() {
        let name = "dew-picker-test-" + UUID().uuidString
        let store = UserDefaults(suiteName: name)!
        defer { store.removePersistentDomain(forName: name) }
        let apps = (0..<10).map { AppEntry(id: String($0), name: "App \($0)", url: URL(fileURLWithPath: "/")) }
        store.set(["5", "2"], forKey: "apps")
        var selection = AppSelection(defaults: store)
        func ids(_ query: String = "") -> [[String]] {
            selection.groups(in: apps, matching: query).map { $0.entries.map(\.id) }
        }
        precondition(ids()[0] == ["2", "5"])
        selection.set("9", enabled: true)
        selection.set("1", enabled: true)
        precondition(ids()[0] == ["1", "9", "2", "5"])
        selection.set("9", enabled: false)
        selection.set("5", enabled: false)
        precondition(ids()[1] == ["5", "9"] && ids("app 9") == [["9"]])
        selection.set("9", enabled: true)
        precondition(ids()[0] == ["9", "1", "2"] && ids()[1] == ["5"])
        for id in ["0","3","4","6","7","8"] {
            selection.set(id, enabled: true)
            selection.set(id, enabled: false)
        }
        selection = AppSelection(defaults: store)
        precondition(ids() == [["9","1","2"], ["8","7","6","4","3"], ["0","5"]])
        precondition(ids("missing").isEmpty)
        print("App selection passed: legacy selection, recency, filtering, toggles and reload")
    }

    static func main() async throws {
        checkPicker()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var allowed = false
        var setupOpened = false
        let session = Session(feedURL: url, captureAllowed: { allowed })
        session.openSetup = { setupOpened = true }
        precondition(!session.automatic && session.selected.isEmpty)

        await session.checkPermissions()
        precondition(session.permissionCount == 0 && !session.permissionsReady)
        session.setEnabled(true)
        precondition(setupOpened && !session.switchIsOn && !session.busy)

        allowed = true
        setupOpened = false
        await session.checkPermissions()
        precondition(session.permissionCount == 1 && session.storageError == .access)
        session.setEnabled(true)
        try await settle(session)
        precondition(!session.switchIsOn && setupOpened && !session.storageReady)

        var db: OpaquePointer?
        precondition(sqlite3_open(url.path, &db) == SQLITE_OK)
        defer { sqlite3_close(db); try? FileManager.default.removeItem(at: url) }
        precondition(sqlite3_exec(db, "CREATE TABLE app(app_id INTEGER, identifier TEXT); CREATE TABLE record(app_id INTEGER, delivered_date REAL);", nil, nil, nil) == SQLITE_OK)
        allowed = false
        await session.checkPermissions()
        precondition(session.storageReady && !session.canCapture && !session.permissionsReady)
        session.setEnabled(true)
        precondition(!session.switchIsOn)
        allowed = true
        await session.checkPermissions()
        precondition(session.permissionsReady && session.permissionCount == 2 && !session.enabled)

        session.setEnabled(true)
        precondition(session.switchIsOn)
        try await settle(session)
        precondition(session.enabled && session.message == nil)
        session.setEnabled(true)
        try await Task.sleep(for: .seconds(2.5))
        precondition(session.enabled && session.switchIsOn)
        session.setEnabled(false)
        precondition(!session.enabled && !session.switchIsOn)
        var finished = false
        session.begin { finished = true }
        try await settle(session)
        precondition(session.enabled && finished)
        allowed = false
        session.refreshCapture()
        precondition(!session.enabled && !session.permissionsReady)
        allowed = true
        session.setEnabled(true)
        try await settle(session)
        precondition(session.enabled)
        precondition(sqlite3_exec(db, "DROP TABLE record", nil, nil, nil) == SQLITE_OK)
        await session.checkPermissions()
        precondition(!session.permissionsReady && !session.enabled && session.storageError == .schema)
        print("Permissions passed: neither, each alone, both, restart, lost access and incompatible schema")
    }
}
