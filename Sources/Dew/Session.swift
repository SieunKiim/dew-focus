import AppKit
import DewCore
import SwiftUI
import UserNotifications

struct AppEntry: Identifiable {
    let id: String
    let name: String
    let url: URL

    static func installed() -> [AppEntry] {
        let fm = FileManager.default
        let paths = ["/Applications", "/Applications/Utilities", "/System/Applications",
                     "/System/Applications/Utilities", fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path]
        var seen = Set<String>()
        var results = [AppEntry]()
        for path in paths {
            let urls = (try? fm.contentsOfDirectory(at: URL(fileURLWithPath: path),
                                                    includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
            for url in urls where url.pathExtension == "app" {
                guard let id = Bundle(url: url)?.bundleIdentifier, id != Bundle.main.bundleIdentifier,
                      seen.insert(id).inserted else { continue }
                let display = fm.displayName(atPath: url.path)
                results.append(AppEntry(id: id, name: display.hasSuffix(".app") ? String(display.dropLast(4)) : display, url: url))
            }
        }
        return results.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct AppSelection {
    private let defaults: UserDefaults
    private(set) var selected: Set<String>
    private var recent: [String]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        selected = Set(defaults.stringArray(forKey: "apps") ?? [])
        recent = defaults.stringArray(forKey: "recentAppChanges") ?? []
    }

    mutating func set(_ id: String, enabled: Bool) {
        guard selected.contains(id) != enabled else { return }
        if enabled { selected.insert(id) } else { selected.remove(id) }
        recent.removeAll { $0 == id }
        recent.insert(id, at: 0)
        let keep = selected.union(recent.lazy.filter { [selected] in !selected.contains($0) }.prefix(5))
        recent.removeAll { !keep.contains($0) }
        defaults.set(Array(selected), forKey: "apps")
        defaults.set(recent, forKey: "recentAppChanges")
    }

    struct Group: Identifiable {
        let id: String
        let entries: [AppEntry]
    }

    func groups(in apps: [AppEntry], matching query: String) -> [Group] {
        // Older versions stored only an unordered set. Preserve the installed
        // apps' name order for entries that have no change history.
        let matches = apps.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        let lookup = Dictionary(uniqueKeysWithValues: matches.map { ($0.id, $0) })
        let changed = recent.compactMap { lookup[$0] }
        let known = Set(recent)
        let other = matches.filter { !known.contains($0.id) }
        return [
            Group(id: "선택한 앱", entries: (changed + other).filter { selected.contains($0.id) }),
            Group(id: "최근 끈 앱", entries: changed.filter { !selected.contains($0.id) }),
            Group(id: "다른 앱", entries: other.filter { !selected.contains($0.id) })
        ].filter { !$0.entries.isEmpty }
    }
}

@MainActor
final class Session: ObservableObject {
    @Published var apps = [AppEntry]()
    @Published private(set) var menuOpening = UUID()
    @Published private(set) var selection = AppSelection()
    var selected: Set<String> { selection.selected }

    func selectApp(_ id: String, enabled: Bool) {
        guard permissionsReady else { return }
        selection.set(id, enabled: enabled)
    }

    @Published var automatic = UserDefaults.standard.bool(forKey: "shortcuts") {
        didSet { UserDefaults.standard.set(automatic, forKey: "shortcuts") }
    }
    private enum State { case off, starting, on, stopping }
    @Published private var state: State = .off {
        didSet {
            if (oldValue == .on) != enabled { icon.setActive(enabled) }
        }
    }
    var enabled: Bool { state == .on }
    var busy: Bool { state != .off && state != .on }
    // Keep the user's intended switch position while the async check runs.
    var switchIsOn: Bool { state == .starting || enabled }
    var status: String {
        switch state {
        case .off: return "꺼짐"
        case .starting: return "켜는 중…"
        case .stopping: return "끄는 중…"
        case .on: return selected.isEmpty ? "켜짐 · 앱을 선택하세요" : "감지 중 · 알림 \(count)개"
        }
    }
    @Published var message: String?
    @Published private(set) var storageReady = false
    @Published private(set) var storageError: FeedError?
    var permissionsReady: Bool { storageReady && canCapture }
    var permissionCount: Int { (storageReady ? 1 : 0) + (canCapture ? 1 : 0) }
    @Published var settings = false
    @Published var count = 0
    @Published var testResult: String?
    @Published var sampleID: UUID?
    @Published var waterStatus: String?
    @Published private(set) var canCapture = false
    private let captureAllowed: () -> Bool
    private let feedURL: URL

    init(feedURL: URL = NotificationFeed.systemURL,
         captureAllowed: @escaping () -> Bool = { CGPreflightScreenCaptureAccess() }) {
        self.feedURL = feedURL
        self.captureAllowed = captureAllowed
    }

    @discardableResult
    func refreshCapture() -> Bool {
        let granted = captureAllowed()
        if canCapture != granted { canCapture = granted }
        if !granted {
            waterStatus = nil
            if enabled { stop() }
        }
        return granted
    }

    func requestCapture() {
        guard !refreshCapture() else { return }
        if CGRequestScreenCaptureAccess() {
            refreshCapture()
        } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    private var monitor: Task<Void, Never>?
    private var testTask: Task<Void, Never>?
    private var testDeadline: Date?
    private let testID = Bundle.main.bundleIdentifier ?? "local.dew.focus"
    private let ripple = Ripple()
    private var startedFocus = false
    let icon = StatusIcon()
    var closeMenu: () -> Void = {}
    var openSetup: () -> Void = {}

    // Revalidate actual access instead of trusting a past onboarding flag.
    @discardableResult
    func checkPermissions() async -> Bool {
        do {
            _ = try await NotificationFeed(url: feedURL).poll([testID])
            guard !Task.isCancelled else { return false }
            storageReady = true
            storageError = nil
        } catch {
            guard !Task.isCancelled else { return false }
            storageReady = false
            storageError = error as? FeedError ?? .schema
            if enabled && storageError != .busy { stop() }
        }
        refreshCapture()
        return permissionsReady
    }

    func load() {
        menuOpening = UUID()
        sampleID = nil
        ripple.onDrop = icon.drop
        ripple.report = { [weak self] in self?.waterStatus = $0 }
        Task {
            let entries = await Task.detached(priority: .utility) { AppEntry.installed() }.value
            apps = entries
        }
    }

    func preview() {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
        closeMenu()
        Task {
            guard await checkPermissions() else { openSetup(); return }
            try? await Task.sleep(for: .milliseconds(250))
            ripple.show(on: screen ?? NSScreen.main)
        }
    }

    func setEnabled(_ requested: Bool) {
        guard !busy, requested != enabled else { return }
        if requested { begin() }
        else { stop() }
    }

    func begin(didStart: (() -> Void)? = nil) {
        guard state == .off else { return }
        if !refreshCapture() {
            openSetup()
            return
        }
        state = .starting
        message = nil
        Task {
            defer {
                if state == .starting { state = .off }
            }
            do {
                let feed = NotificationFeed(url: feedURL)
                _ = try await feed.poll(selected.union([testID]))
                storageReady = true
                storageError = nil
                guard refreshCapture() else { openSetup(); return }
                if automatic {
                    do { try await Focus.set(true) }
                    catch {
                        message = "Dew On 실행 실패 · 단축어와 집중 모드를 확인하세요."
                        return
                    }
                    startedFocus = true
                }
                count = 0
                testResult = nil
                state = .on
                monitor = Task { await observe(feed) }
                didStart?()
            } catch {
                report(error)
                openSetup()
            }
        }
    }

    private func observe(_ feed: NotificationFeed) async {
        var retries = 0
        var lastRipple = Date.distantPast
        var lastCaptureCheck = Date.distantPast
        while !Task.isCancelled {
            do {
                let deliveries = try await feed.poll(selected.union([testID]))
                guard !Task.isCancelled else { return }
                retries = 0
                let matches = deliveries.filter { selected.contains($0.app) }
                let now = Date()
                if now.timeIntervalSince(lastCaptureCheck) >= 3 {
                    guard refreshCapture() else { closeMenu(); return }
                    lastCaptureCheck = now
                }
                var testMatch = false
                if let deadline = testDeadline {
                    if now > deadline {
                        testResult = "테스트 알림 미감지 · 알림 허용과 저장소를 확인하세요."
                        testDeadline = nil
                    } else if deliveries.contains(where: { $0.app == testID }) {
                        testResult = "테스트 알림 감지 성공"
                        testMatch = true
                        testDeadline = nil
                    }
                }
                if !matches.isEmpty { count += matches.count }
                if testMatch || (!matches.isEmpty && now.timeIntervalSince(lastRipple) >= 2.2) {
                    guard refreshCapture() else { return }
                    lastRipple = now
                    ripple.show()
                }
            } catch {
                guard !Task.isCancelled else { return }
                retries += 1
                if retries >= 3 {
                    report(error)
                    closeMenu()
                    stop()
                    return
                }
            }
            do { try await Task.sleep(for: .milliseconds(750)) } catch { return }
        }
    }

    private func report(_ error: Error) {
        storageReady = false
        storageError = error as? FeedError ?? .schema
    }

    func stop(completion: (() -> Void)? = nil) {
        monitor?.cancel()
        testTask?.cancel()
        testDeadline = nil
        ripple.hide()
        state = startedFocus ? .stopping : .off
        guard startedFocus else { completion?(); return }
        Task {
            do { try await Focus.set(false) }
            catch { message = "Dew Off 실행 실패 · 집중 모드를 직접 꺼 주세요." }
            startedFocus = false
            state = .off
            completion?()
        }
    }

    func testDelivery() {
        guard enabled, testDeadline == nil else { return }
        testTask?.cancel()
        testTask = Task {
            let center = UNUserNotificationCenter.current()
            do {
                let allowed = try await center.requestAuthorization(options: [.alert])
                guard !Task.isCancelled else { return }
                guard allowed else { testResult = "시스템 설정에서 Dew 알림을 허용하세요."; return }
                let content = UNMutableNotificationContent()
                content.title = "Dew"
                content.body = "알림 감지 테스트"
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 3, repeats: false)
                let request = UNNotificationRequest(identifier: "dew-check", content: content, trigger: trigger)
                try await center.add(request)
                guard !Task.isCancelled else { return }
                testDeadline = Date().addingTimeInterval(15)
                testResult = "테스트 알림 감지 대기 중…"
                closeMenu()
            } catch { testResult = "테스트 알림을 예약할 수 없어요." }
        }
    }
}
