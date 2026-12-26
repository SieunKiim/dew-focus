import AppKit
import SwiftUI
import CoreVideo

/// Local sample used by both the menu and the offline renderer.
@MainActor
enum WaterSample {
    static let side = 600
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let format = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    static func make() -> (CVPixelBuffer, CGImage)? {
        var buffer: CVPixelBuffer?
        let attrs: [CFString: Any] = [kCVPixelBufferMetalCompatibilityKey: true,
                                       kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]]
        guard CVPixelBufferCreate(nil, side, side, kCVPixelFormatType_32BGRA,
                                  attrs as CFDictionary, &buffer) == kCVReturnSuccess,
              let buffer, CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        guard let context = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                space: space, bitmapInfo: format) else { return nil }
        draw(in: context)
        guard let image = context.makeImage() else { return nil }
        return (buffer, image)
    }

    static func draw(in c: CGContext) {
        c.scaleBy(x: 2, y: 2)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        defer { NSGraphicsContext.restoreGraphicsState() }
        let gradient = NSGradient(starting: NSColor(srgbRed: 0.15, green: 0.26, blue: 0.33, alpha: 1),
                                  ending: NSColor(srgbRed: 0.045, green: 0.09, blue: 0.15, alpha: 1))!
        gradient.draw(in: CGRect(x: 0, y: 0, width: 300, height: 300), angle: -45)
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ opacity: CGFloat) {
            (text as NSString).draw(at: NSPoint(x: x, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .medium),
                .foregroundColor: NSColor.white.withAlphaComponent(opacity)])
        }
        NSColor.white.withAlphaComponent(0.075).setFill()
        NSRect(x: 0, y: 272, width: 300, height: 28).fill()
        label("Dew", 15, 278, 12, 0.95)
        label("12월 26일 (토)   오후 5:54", 153, 278, 12, 0.96)
        NSColor.white.withAlphaComponent(0.105).setFill()
        for i in stride(from: 0, through: 300, by: 16) {
            NSRect(x: CGFloat(i), y: 0, width: 0.5, height: 272).fill()
            NSRect(x: 0, y: CGFloat(i), width: 300, height: 0.5).fill()
        }
        label("아침의 기록", 24, 205, 22, 1)
        label("작은 이슬 한 방울이 잎 끝에 맺혔다.", 24, 168, 14, 0.94)
        label("바람이 불자 물 위로 톡 떨어졌다.", 24, 141, 14, 0.94)
        label("잔물결이 천천히 퍼져 나갔다.", 24, 114, 14, 0.94)
        label("01   /   03", 24, 29, 11, 0.65)
        c.flush()
    }

}

struct SampleView: NSViewRepresentable {
    let onDrop: (CFTimeInterval) -> Void

    func makeNSView(context: Context) -> NSView {
        let bounds = NSRect(x: 0, y: 0, width: 300, height: 300)
        guard let renderer = WaterRenderer.shared, let (buffer, image) = WaterSample.make() else {
            return NSTextField(labelWithString: "Metal 샘플을 표시할 수 없어요.")
        }
        let base = NSImageView(frame: bounds)
        base.image = NSImage(cgImage: image, size: bounds.size)
        base.imageScaling = .scaleAxesIndependently
        let water = WaterView(frame: bounds, renderer: renderer, waitForFrame: true)
        water.onDrop = onDrop
        water.autoresizingMask = [.width, .height]
        base.addSubview(water)
        water.update(buffer)
        return base
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
