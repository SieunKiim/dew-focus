import AppKit
import DewCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let session = Session()
    private let popover = NSPopover()
    private var item: NSStatusItem!
    private var setupWindow: NSWindow?
    private var routing: Task<Void, Never>?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--check-access") {
            session.refreshCapture()
            print("Screen capture:", session.canCapture, "Reduce motion:", NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
            Task {
                do {
                    _ = try await NotificationFeed().poll([Bundle.main.bundleIdentifier ?? "local.dew.focus"])
                    print("Readable usernoted schema")
                    NSApp.terminate(nil)
                } catch {
                    print("Notification feed unavailable:", error)
                    exit(1)
                }
            }
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.target = self
        item.button?.action = #selector(toggleMenu)
        session.icon.button = item.button
        session.closeMenu = { [weak self] in self?.popover.performClose(nil) }
        session.openSetup = { [weak self] in self?.showSetup() }
        popover.behavior = .transient
        let controller = NSHostingController(rootView: DewMenu(session: session))
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        if CommandLine.arguments.contains("--smoke-test") {
            runSmokeTest(controller)
        } else {
            routeToSetupOrMenu(launching: true)
        }
    }

    private func routeToSetupOrMenu(launching: Bool) {
        routing?.cancel()
        routing = Task {
            let ready = await session.checkPermissions()
            guard !Task.isCancelled else { return }
            if !ready || setupWindow?.isVisible == true ||
                (launching && !UserDefaults.standard.bool(forKey: "didFinishSetup")) {
                showSetup()
            } else if !launching {
                presentMenu()
            }
        }
    }

    private func runSmokeTest(_ controller: NSHostingController<DewMenu>) {
        Task {
            guard item.button?.image?.isTemplate == true,
                  item.button?.image?.size == DewMark.size else { exit(1) }
            let entries = AppEntry.installed()
            precondition(!entries.isEmpty && item.button?.image != nil)
            session.apps = entries
            try? await Task.sleep(for: .milliseconds(400))
            presentMenu()
            try? await Task.sleep(for: .milliseconds(500))
            let shown = popover.isShown
            // Opt in separately so the regular UI test never reads the real store.
            if CommandLine.arguments.contains("--check-switch") {
                guard !session.automatic, session.selected.isEmpty else {
                    print("Switch check requires manual mode and no selected apps")
                    exit(1)
                }
                session.setEnabled(true)
                guard session.switchIsOn else { exit(1) }
                try? await Task.sleep(for: .seconds(2.6))
                guard session.enabled, popover.isShown else {
                    print("Switch check failed:", session.message ?? session.status)
                    exit(1)
                }
                session.setEnabled(false)
                guard !session.switchIsOn else { exit(1) }
                print("Switch stayed on across multiple reads and turned off")
            }
            print("Menu shown:", shown)
            print("Menu ready, apps:", entries.count, "size:", popover.contentSize)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, WaterRenderer.shared != nil {
                let resting = item.button?.image
                session.sampleID = UUID()
                try? await Task.sleep(for: .milliseconds(550))
                @MainActor func findWater(_ view: NSView) -> WaterView? {
                    if let water = view as? WaterView { return water }
                    for child in view.subviews {
                        if let water = findWater(child) { return water }
                    }
                    return nil
                }
                let sampleFrames = findWater(controller.view)?.renderedFrames ?? 0
                print("Refracted preview frames:", sampleFrames)
                guard sampleFrames >= 2, item.button?.image !== resting,
                      item.button?.image === session.icon.image else { exit(1) }
                print("Menu bar icon animated with sample")
                session.sampleID = nil
            }
            session.settings = true
            try? await Task.sleep(for: .milliseconds(400))
            print("Settings size:", popover.contentSize)
            popover.performClose(nil)
            let testRipple = Ripple()
            testRipple.show()
            defer { testRipple.hide() }
            try? await Task.sleep(for: .milliseconds(350))
            let panels = NSApp.windows.filter { $0.isVisible && $0 is NSPanel && $0.ignoresMouseEvents }
            let panel = panels.first { $0.frame.width == Ripple.side && !$0.isKeyWindow }
            let frames = (panel?.contentView as? WaterView)?.renderedFrames ?? 0
            let visible = panel != nil && (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ||
                WaterRenderer.shared == nil || frames > 1)
            print("Metal frames before check:", frames)
            try? await Task.sleep(for: .seconds(2.3))
            let hidden = panels.allSatisfy { !$0.isVisible }
            print("Non-key click-through ripple:", visible, "dismissed:", hidden)
            if !shown || !visible || !hidden { exit(1) }
            NSApp.terminate(nil)
        }
    }

    private func showSetup() {
        popover.performClose(nil)
        if let window = setupWindow, window.isVisible {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 484, height: 636),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.identifier = NSUserInterfaceItemIdentifier("DewSetup")
        window.title = "Dew 시작하기"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.contentView = NSHostingView(rootView: Welcome(session: session) { [weak window] in
            UserDefaults.standard.set(true, forKey: "didFinishSetup")
            window?.close()
        })
        window.center()
        setupWindow = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func toggleMenu() {
        if popover.isShown { popover.performClose(nil); return }
        routeToSetupOrMenu(launching: false)
    }

    private func presentMenu() {
        guard let button = item.button else { return }
        session.load()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if session.busy { return .terminateCancel }
        guard session.enabled else { return .terminateNow }
        if !session.automatic { session.stop(); return .terminateNow }
        session.stop { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }
}


@main
enum DewApp {
    @MainActor
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
