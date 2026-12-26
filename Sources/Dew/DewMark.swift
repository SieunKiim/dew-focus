import AppKit
import SwiftUI

/// Drawn at menu bar scale in points. A template lets macOS choose the ink
/// for wallpaper, highlight and appearance changes.
enum DewMark {
    static let size = NSSize(width: 20, height: 20)
    static let fall: TimeInterval = 0.19
    static let duration: TimeInterval = 0.86

    static func image(active: Bool, elapsed: TimeInterval = 0) -> NSImage {
        let image = NSImage(size: size, flipped: false) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            draw(in: context, active: active, elapsed: elapsed)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = active ? "Dew · 감지 중" : "Dew · 꺼짐"
        return image
    }

    static func draw(in c: CGContext, active: Bool, elapsed: TimeInterval) {
        func ease(_ start: Double, _ end: Double) -> Double {
            let t = min(1, max(0, (elapsed - start) / (end - start)))
            return t * t * (3 - 2 * t)
        }
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: 0, y: size.height)
        c.scaleBy(x: 1, y: -1)
        c.setLineCap(.round)
        c.setLineJoin(.round)
        c.setStrokeColor(gray: 0, alpha: 1)
        c.setFillColor(gray: 0, alpha: 1)

        // Open the far side of the outer ellipse so the drop has breathing room.
        let impact = ease(fall, fall + 0.18) - ease(fall + 0.18, duration)
        let outer = 1 + 0.09 * impact
        c.saveGState()
        c.translateBy(x: 10, y: 14.6)
        c.scaleBy(x: outer, y: outer)
        c.setLineWidth(1.22)
        c.move(to: CGPoint(x: -5.35, y: -2.74))
        c.addCurve(to: CGPoint(x: -8.55, y: 0), control1: CGPoint(x: -7.36, y: -2.10),
                   control2: CGPoint(x: -8.55, y: -1.14))
        c.addCurve(to: CGPoint(x: 8.55, y: 0), control1: CGPoint(x: -8.55, y: 4.84),
                   control2: CGPoint(x: 8.55, y: 4.84))
        c.addCurve(to: CGPoint(x: 5.35, y: -2.74), control1: CGPoint(x: 8.55, y: -1.14),
                   control2: CGPoint(x: 7.36, y: -2.10))
        c.strokePath()
        c.restoreGState()

        let inner = 1 - 0.65 * ease(0.08, fall) + 0.90 * ease(fall, 0.38) - 0.25 * ease(0.38, 0.74)
        c.setLineWidth(1.12)
        c.strokeEllipse(in: CGRect(x: 10 - 4.6 * inner, y: 14.6 - 1.34 * inner,
                                   width: 9.2 * inner, height: 2.68 * inner))

        // Accelerate into the surface, then let a new bead form at the tip.
        let descent = pow(min(elapsed / fall, 1), 2)
        let vanish = ease(fall, fall + 0.085)
        let returnDrop = ease(0.43, duration)
        let scale = 1 - vanish + returnDrop
        guard scale > 0.01 else { return }
        let height = 9.0 * scale * (returnDrop > 0 ? 1 : 1 - 0.32 * descent)
        let bottom = returnDrop > 0 ? 1.4 + height : 10.4 + 4.2 * descent
        let radius = 3.55 * scale
        c.translateBy(x: 10, y: bottom)
        c.move(to: CGPoint(x: 0, y: -height))
        c.addCurve(to: CGPoint(x: -radius, y: -height * 0.385),
                   control1: CGPoint(x: -radius * 0.23, y: -height * 0.87),
                   control2: CGPoint(x: -radius, y: -height * 0.61))
        c.addCurve(to: .zero, control1: CGPoint(x: -radius, y: -height * 0.16),
                   control2: CGPoint(x: -radius * 0.56, y: 0))
        c.addCurve(to: CGPoint(x: radius, y: -height * 0.385),
                   control1: CGPoint(x: radius * 0.56, y: 0),
                   control2: CGPoint(x: radius, y: -height * 0.16))
        c.addCurve(to: CGPoint(x: 0, y: -height),
                   control1: CGPoint(x: radius, y: -height * 0.61),
                   control2: CGPoint(x: radius * 0.23, y: -height * 0.87))
        c.closePath()
        c.setLineWidth((active ? 0.85 : 1.42) * scale)
        c.drawPath(using: active ? .fillStroke : .stroke)
    }
}

@MainActor
final class StatusIcon: ObservableObject {
    weak var button: NSStatusBarButton? {
        didSet { refresh() }
    }
    @Published private(set) var image = DewMark.image(active: false)
    private var active = false
    private var animation: Task<Void, Never>?

    func setActive(_ value: Bool) {
        animation?.cancel()
        active = value
        refresh()
    }

    private func refresh() {
        display(DewMark.image(active: active))
        button?.toolTip = image.accessibilityDescription
        button?.setAccessibilityLabel(image.accessibilityDescription)
    }

    private func display(_ next: NSImage) {
        image = next
        button?.image = next
    }

    /// Both the icon and the Metal surface use this same monotonic clock.
    func drop(at start: CFTimeInterval) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        animation?.cancel()
        animation = Task { [weak self] in
            while let self, !Task.isCancelled {
                let elapsed = CACurrentMediaTime() - start
                guard elapsed < DewMark.duration else {
                    refresh()
                    return
                }
                display(DewMark.image(active: active, elapsed: elapsed))
                do { try await Task.sleep(for: .milliseconds(16)) } catch { return }
            }
        }
    }
}

struct DewBadge: View {
    @ObservedObject var icon: StatusIcon
    var body: some View {
        Image(nsImage: icon.image)
            .renderingMode(.template).resizable().frame(width: 25, height: 25)
            .accessibilityHidden(true)
    }
}
