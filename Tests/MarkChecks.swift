import AppKit
import ImageIO
import UniformTypeIdentifiers

@main
struct MarkChecks {
    static func context(_ width: Int, _ height: Int) -> CGContext {
        CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                  bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }

    static func render(active: Bool, time: Double, scale: Int) -> CGImage {
        let side = scale * 20
        let c = context(side, side)
        c.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
        DewMark.draw(in: c, active: active, elapsed: time)
        return c.makeImage()!
    }

    static func preview(_ time: Double) -> CGImage {
        let c = context(480, 260)
        for active in [false, true] {
            let x = active ? 240 : 0
            c.setFillColor(red: active ? 0.08 : 0.94, green: active ? 0.16 : 0.97,
                           blue: active ? 0.22 : 0.98, alpha: 1)
            c.fill(CGRect(x: x, y: 0, width: 240, height: 260))
            let icon = render(active: active, time: time, scale: 7)
            c.saveGState()
            c.clip(to: CGRect(x: x + 50, y: 80, width: 140, height: 140), mask: icon)
            c.setFillColor(red: active ? 0.88 : 0.08, green: active ? 0.98 : 0.16,
                           blue: active ? 1 : 0.22, alpha: 1)
            c.fill(CGRect(x: x, y: 0, width: 240, height: 260))
            c.restoreGState()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
            let label: NSString = active ? "ON" : "OFF"
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedSystemFont(ofSize: 17, weight: .medium),
                .foregroundColor: NSColor(white: active ? 1 : 0, alpha: 0.68)
            ]
            label.draw(at: CGPoint(x: CGFloat(x + 120) - label.size(withAttributes: attrs).width/2, y: 38),
                       withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
        }
        return c.makeImage()!
    }

    static func main() {
        for scale in [1, 2] {
            for active in [false, true] {
                let idle = render(active: active, time: 0, scale: scale)
                func pixels(_ image: CGImage) -> Data { image.dataProvider!.data! as Data }
                precondition(pixels(idle) == pixels(render(active: active, time: 1, scale: scale)))
                precondition(pixels(idle) != pixels(render(active: active, time: DewMark.fall, scale: scale)))
                precondition(pixels(idle)[(7 * scale * idle.width + 10 * scale) * 4 + 3] == (active ? 255 : 0))
            }
        }
        print("Menu marks passed at 1x and 2x")
        let still = CGImageDestinationCreateWithURL(URL(fileURLWithPath: ".build/mark.png") as CFURL,
            UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(still, preview(0), nil)
        precondition(CGImageDestinationFinalize(still))
        let gif = CGImageDestinationCreateWithURL(URL(fileURLWithPath: "dist/Dew-icon.gif") as CFURL,
            UTType.gif.identifier as CFString, 32, nil)!
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary:
            [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for i in 0..<32 {
            let time = Double(i) * 0.03
            let delay = i == 0 ? 0.55 : (i == 31 ? 1.05 : 0.03)
            CGImageDestinationAddImage(gif, preview(time), [kCGImagePropertyGIFDictionary:
                [kCGImagePropertyGIFDelayTime: delay]] as CFDictionary)
        }
        precondition(CGImageDestinationFinalize(gif))
    }
}
