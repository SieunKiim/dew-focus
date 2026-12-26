import AppKit
import SwiftUI

@MainActor
final class Ripple {
    static let side: CGFloat = 400
    var onDrop: ((CFTimeInterval) -> Void)?
    var report: (String) -> Void = { _ in }
    private var capture: CornerCapture?
    private var panel: NSPanel?
    private var dismissal: Task<Void, Never>?

    func hide() {
        dismissal?.cancel()
        (panel?.contentView as? WaterView)?.firstFrame = nil
        capture?.stop()
        capture = nil
        (panel?.contentView as? WaterView)?.isPaused = true
        panel?.orderOut(nil)
        panel = nil
    }

    func show(on screen: NSScreen? = NSScreen.main) {
        guard let screen else { return }
        hide()
        let frame = screen.frame
        let size = min(Self.side, frame.height, frame.width)
        let rect = NSRect(x: frame.maxX - size, y: frame.maxY - size, width: size, height: size)
        let panel = NSPanel(contentRect: rect, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false, screen: nil)
        panel.setFrame(rect, display: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let testing = CommandLine.arguments.contains("--smoke-test")
        let live = !reduced && !testing && CGPreflightScreenCaptureAccess()
        guard live || reduced || testing else {
            report("화면 기록 권한 필요")
            return
        }
        if !reduced, let renderer = WaterRenderer.shared {
            let surface = WaterView(frame: NSRect(origin: .zero, size: rect.size), renderer: renderer, waitForFrame: live)
            surface.onDrop = onDrop
            panel.contentView = surface
        } else {
            panel.contentView = NSHostingView(rootView: CornerGlow())
            report(reduced ? "동작 줄이기 사용 중" : "Metal 사용 불가 · 기본 효과")
        }
        panel.orderFrontRegardless()
        self.panel = panel
        guard let surface = panel.contentView as? WaterView, live else {
            scheduleDismissal()
            return
        }
        report("화면 연결 중…")
        // Start the animation clock only after receiving a usable frame.
        // Otherwise the main wave could have passed before capture starts.
        surface.firstFrame = { [weak self] in
            self?.report("최근 물결 · 실제 화면 굴절")
            self?.scheduleDismissal()
        }
        capture = CornerCapture(view: surface, screen: screen, side: size, windowID: CGWindowID(panel.windowNumber))
        dismissal = Task { [weak self, weak surface] in
            do { try await Task.sleep(for: .seconds(1.25)) } catch { return }
            guard let self, let surface, surface.firstFrame != nil else { return }
            capture?.stop()
            capture = nil
            surface.playGlint()
            report("화면 연결 실패 · 권한 확인 후 다시 시도하세요.")
            scheduleDismissal()
        }
    }

    private func scheduleDismissal() {
        dismissal?.cancel()
        let lifetime = 2.25 + (panel?.contentView is WaterView ? DewMark.fall : 0)
        dismissal = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(lifetime)) } catch { return }
            self?.hide()
        }
    }
}

private struct CornerGlow: View {
    @State private var visible = false

    var body: some View {
        RadialGradient(colors: [.cyan.opacity(0.55), .clear], center: UnitPoint(x: 0.905, y: 0.09),
                       startRadius: 0, endRadius: 125)
            .opacity(visible ? 0 : 1)
            .onAppear { withAnimation(.easeOut(duration: 2)) { visible = true } }
    }
}
