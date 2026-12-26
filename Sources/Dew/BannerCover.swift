import AppKit
import CoreImage
import DewCore

/// Only a rendering hint. A full-screen Notification Center window alone may
/// also be the history panel, so require the banner event before covering it.
struct BannerLifetime {
    private var deadline: TimeInterval = 0
    private var lastVisible: TimeInterval?

    mutating func start(now: TimeInterval) {
        deadline = now + 8
        lastVisible = nil
    }

    mutating func keepCover(visible: Bool, now: TimeInterval) -> Bool {
        guard now < deadline else { return false }
        if visible { lastVisible = now }
        return now - (lastVisible ?? (deadline - 8)) < 0.35
    }
}

@MainActor
final class BannerCover {
    private var watcher: Process?
    private var reader: Task<Void, Never>?
    private var lifetime = BannerLifetime()
    private var dismissal: Task<Void, Never>?
    private var panel: NSPanel?
    private var capture: CornerCapture?
    private let context = CIContext(options: [.cacheIntermediates: false])
    var report: (String) -> Void = { _ in }

    func start() {
        stop()
        let process = Process()
        let output = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/log")
        // Request only the banner presentation event. Never decode its payload.
        let predicate = """
            process == "NotificationCenter" AND category == "application" AND \
            eventMessage CONTAINS "] displaying as banner,"
            """
        process.arguments = ["stream", "--level", "info", "--style", "ndjson", "--predicate", predicate]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { report("배너 가리기 시작 실패"); return }
        watcher = process
        report("배너 표시 신호 대기 중")
        reader = Task { [weak self] in
            defer {
                if process.isRunning { process.terminate() }
                if self?.watcher === process {
                    self?.watcher = nil
                    self?.hide()
                    self?.report("배너 감지 중단 · 기본 배너가 보일 수 있어요.")
                }
            }
            await readLogLines(from: output) { [weak self] line in
                guard let self, self.watcher === process else { return }
                if line.contains("] displaying as banner,") { self.cover() }
            }
        }
    }

    func stop() {
        reader?.cancel()
        reader = nil
        if let watcher, watcher.isRunning { watcher.terminate() }
        watcher = nil
        hide()
    }

    private func hide() {
        dismissal?.cancel()
        dismissal = nil
        panel?.orderOut(nil)
        panel = nil
        capture?.stop()
        capture = nil
    }

    private func cover() {
        guard let screen = NSScreen.screens.first, CGPreflightScreenCaptureAccess() else {
            report("배너 가리기 · 화면 기록 권한 확인 필요")
            return
        }
        lifetime.start(now: ProcessInfo.processInfo.systemUptime)
        guard panel == nil else { return }
        let area = screen.frame
        let height = min(area.height, max(0, area.maxY - screen.visibleFrame.maxY) + 154)
        let width = min(area.width, 406)
        let rect = NSRect(x: area.maxX - width, y: area.maxY - height, width: width, height: height)
        let overlay = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false, screen: nil)
        overlay.setFrame(rect, display: false)
        overlay.hasShadow = false
        overlay.hidesOnDeactivate = false
        overlay.ignoresMouseEvents = true
        overlay.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        let image = NSImageView(frame: NSRect(origin: .zero, size: rect.size))
        image.imageScaling = .scaleAxesIndependently
        overlay.contentView = image
        panel = overlay
        capture = CornerCapture(screen: screen, size: rect.size, windowID: CGWindowID(overlay.windowNumber),
                                masking: true) { [weak self, weak overlay, weak image] buffer in
            guard let self, let overlay, self.panel === overlay, let image else { return }
            guard let buffer else {
                overlay.orderOut(nil)
                self.report("배너 가리기 실패 · 화면 연결을 확인하세요.")
                return
            }
            let frame = CIImage(cvPixelBuffer: buffer)
            guard let cgImage = self.context.createCGImage(frame, from: frame.extent) else { return }
            image.image = NSImage(cgImage: cgImage, size: rect.size)
            if !overlay.isVisible {
                overlay.orderFrontRegardless()
                self.report("최근 배너 · 가림 화면 표시")
            }
        }
        dismissal = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                guard let self else { return }
                let visible = Self.hasNotificationWindow()
                if !self.lifetime.keepCover(visible: visible, now: ProcessInfo.processInfo.systemUptime) {
                    if self.panel?.isVisible != true { self.report("배너 가리기 실패 · 표시할 배경이 없어요.") }
                    self.hide()
                    return
                }
            }
        }
    }

    private static func hasNotificationWindow() -> Bool {
        let pids = Set(NSRunningApplication.runningApplications(withBundleIdentifier: CornerCapture.centerID)
            .map(\.processIdentifier))
        guard !pids.isEmpty, let windows = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID
        ) as? [[String: Any]] else { return false }
        return windows.contains { item in
            guard let pid = item[kCGWindowOwnerPID as String] as? Int32,
                  let layer = item[kCGWindowLayer as String] as? Int else { return false }
            return pids.contains(pid) && layer > 0
        }
    }
}
