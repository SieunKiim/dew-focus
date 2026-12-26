import AppKit
import Metal
import ImageIO
import UniformTypeIdentifiers

// Run with Tests/check-water.sh. Uses a generated test card, never the user's screen.
@main @MainActor
enum WaterChecks {
    static let side = 600
    static let bytesPerRow = side * 4
    static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    static let format = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue

    static func context() -> CGContext {
        CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow, space: space, bitmapInfo: format)!
    }

    static func main() {
        guard let renderer = WaterRenderer.shared else { fatalError("Metal initialization failed") }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
            width: side, height: side, mipmapped: false)
        descriptor.storageMode = .shared
        descriptor.usage = [.shaderRead, .renderTarget]
        let (buffer, image) = WaterSample.make()!
        let wrapped = renderer.texture(from: buffer)!
        defer { withExtendedLifetime(wrapped) {} }
        let input = CVMetalTextureGetTexture(wrapped)!
        let output = renderer.device.makeTexture(descriptor: descriptor)!
        let background = context()
        background.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let area = MTLRegionMake2D(0, 0, side, side)
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = output
        pass.colorAttachments[0].storeAction = .store
        let overlay = context()
        let first = SIMD4<Float>(0.905, 0.09, 0, 1)
        let second = SIMD4<Float>(0.785, 0.135, 0.23, 0.65)
        let third = SIMD4<Float>(0.92, 0.21, 0.42, 0.47)
        let plans = [[first], [first, second], [first, second, third]].map { DropPattern(drops: $0) }
        var plan = plans[0]
        for _ in 0..<1000 {
            let drops = DropPattern.random().drops
            precondition((1...3).contains(drops.count) && drops[0].z == 0 && drops[0].w == 1)
            for drop in drops { precondition((0.75...0.96).contains(drop.x) && (0.04...0.23).contains(drop.y)) }
            for (a,b) in zip(drops, drops.dropFirst()) {
                precondition((0.169...0.291).contains(b.z - a.z) && b.w < a.w)
            }
        }
        func render(_ seconds: Float, live: Bool = true, source: MTLTexture? = nil) -> CGImage {
            let command = renderer.encode(into: pass, seconds: seconds,
                                          background: live ? (source ?? input) : nil, pattern: plan)!
            command.commit()
            command.waitUntilCompleted()
            precondition(command.status == .completed)
            output.getBytes(overlay.data!, bytesPerRow: bytesPerRow, from: area, mipmapLevel: 0)
            return overlay.makeImage()!
        }
        func nonzeroAlpha() -> Int {
            let data = overlay.data!.assumingMemoryBound(to: UInt8.self)
            return (0..<(side*side)).reduce(0) { $0 + (data[$1 * 4 + 3] > 0 ? 1 : 0) }
        }
        // An edge must travel in both directions, even with zero color in
        // the dark half. A stationary edge with painted highlights fails.
        let stripe = renderer.device.makeTexture(descriptor: descriptor)!
        let row = Array(repeating: UInt32(0xff000000), count: side/2)
            + Array(repeating: UInt32(0xffffffff), count: side/2)
        let card = Array(Array(repeating: row, count: side).joined())
        stripe.replace(region: area, mipmapLevel: 0, withBytes: card, bytesPerRow: bytesPerRow)
        func edgeValue(x: Int) -> UInt8 {
            overlay.data!.assumingMemoryBound(to: UInt8.self)[(side * 5 + x) * 4]
        }
        _ = render(0.50, source: stripe)
        precondition(edgeValue(x: 294) > 210)
        _ = render(0.68, source: stripe)
        precondition(edgeValue(x: 304) < 35)
        _ = render(0)
        precondition(nonzeroAlpha() == 0)
        _ = render(0.52, live: false)
        let fallback = nonzeroAlpha()
        precondition(fallback > 1000)
        _ = render(0.52)
        let live = nonzeroAlpha()
        let pixels = overlay.data!.assumingMemoryBound(to: UInt8.self)
        let original = background.data!.assumingMemoryBound(to: UInt8.self)
        var displaced = 0
        for y in 0..<side {
            for x in 0..<side {
                let i = (y * side + x) * 4
                if x < 180 || y > 420 { precondition(pixels[i+3] == 0) }
                if pixels[i+3] == 255 && abs(Int(pixels[i])-Int(original[i])) > 55 { displaced += 1 }
            }
        }
        precondition(displaced > 100)
        _ = render(2.2)
        precondition(nonzeroAlpha() == 0)
        func frame(_ time: Float, _ pattern: DropPattern) -> Data {
            plan = pattern
            _ = render(time)
            return Data(bytes: overlay.data!, count: side * bytesPerRow)
        }
        for i in 1...2 {
            let onset = plans[i].drops[i].z
            precondition(frame(onset - 0.02, plans[i]) == frame(onset - 0.02, plans[i-1]))
            precondition(frame(onset + 0.15, plans[i]) != frame(onset + 0.15, plans[i-1]))
            _ = render(2.2)
            precondition(nonzeroAlpha() == 0)
        }
        print("Water checks passed. Lit pixels:", fallback, "refracted area:", live, "strongly displaced:", displaced)
        guard CommandLine.arguments.contains("--demo") else { return }
        plan = plans[2]
        let url = URL(fileURLWithPath: "dist/Dew-preview.gif")
        let gif = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, 68, nil)!
        CGImageDestinationSetProperties(gif, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let bounds = CGRect(x: 0, y: 0, width: side, height: side)
        for i in 0..<68 {
            autoreleasepool {
                let composite = context()
                composite.draw(background.makeImage()!, in: bounds)
                composite.draw(render(Float(i) * 0.04), in: bounds)
                let image = composite.makeImage()!
                if i == 19 {
                    let png = URL(fileURLWithPath: ".build/water-frame.png")
                    let dst = CGImageDestinationCreateWithURL(png as CFURL, UTType.png.identifier as CFString, 1, nil)!
                    CGImageDestinationAddImage(dst, image, nil)
                    precondition(CGImageDestinationFinalize(dst))
                }
                CGImageDestinationAddImage(gif, image, [kCGImagePropertyGIFDictionary:
                    [kCGImagePropertyGIFDelayTime: 0.04]] as CFDictionary)
            }
        }
        precondition(CGImageDestinationFinalize(gif))
    }
}
