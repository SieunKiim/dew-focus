import MetalKit
import CoreVideo

/// One full-screen triangle. Alpha is zero between wavefronts, so the actual
/// desktop remains visible everywhere except the narrow moving lens.
@MainActor
final class WaterRenderer {
    static let shared = WaterRenderer()
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private var cache: CVMetalTextureCache?
    private let empty: MTLTexture

    private init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let empty = device.makeTexture(descriptor: .texture2DDescriptor(
                pixelFormat: .bgra8Unorm, width: 1, height: 1, mipmapped: false)) else { return nil }
        self.device = device
        self.queue = queue
        self.empty = empty
        do {
            // Compiled once per app launch, including on Command Line Tools installations.
            let lib = try device.makeLibrary(source: Self.source, options: nil)
            let state = MTLRenderPipelineDescriptor()
            state.vertexFunction = lib.makeFunction(name: "waterVertex")
            state.fragmentFunction = lib.makeFunction(name: "waterFragment")
            state.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: state)
        } catch {
            NSLog("Dew water shader: %@", error.localizedDescription)
            return nil
        }
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
    }

    func texture(from pixelBuffer: CVPixelBuffer) -> CVMetalTexture? {
        guard let cache else { return nil }
        var wrapped: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, pixelBuffer, nil, .bgra8Unorm,
            CVPixelBufferGetWidth(pixelBuffer), CVPixelBufferGetHeight(pixelBuffer), 0, &wrapped)
        return wrapped
    }

    func encode(into pass: MTLRenderPassDescriptor, seconds: Float, background: MTLTexture?,
                pattern: DropPattern) -> MTLCommandBuffer? {
        guard let command = queue.makeCommandBuffer(),
              let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var params = SIMD2<Float>(seconds, background == nil ? 0 : Float(pattern.drops.count))
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&params, length: MemoryLayout.size(ofValue: params), index: 0)
        pattern.drops.withUnsafeBytes { bytes in
            encoder.setFragmentBytes(bytes.baseAddress!, length: bytes.count, index: 1)
        }
        encoder.setFragmentTexture(background ?? empty, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        return command
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Vertex { float4 position [[position]]; float2 uv; };
    vertex Vertex waterVertex(uint id [[vertex_id]]) {
        float2 uv = float2((id << 1) & 2, id & 2);
        return {float4(uv * float2(2, -2) + float2(-1, 1), 0, 1), uv};
    }

    fragment float4 waterFragment(Vertex in [[stage_in]], texture2d<float> desktop [[texture(0)]],
                                   constant float2 &params [[buffer(0)]],
                                   constant float4 *drops [[buffer(1)]]) {
        constexpr sampler linearClamp(coord::normalized, address::clamp_to_edge, filter::linear);
        float t = params.x;
        // Fade into the real desktop at the interior borders of the panel.
        float edge = smoothstep(0.0f, 0.10f, min(in.uv.x, 1.0f - in.uv.y));
        if (params.y == 0.0f) {
            float2 offset = in.uv - drops[0].xy;
            float pulse = smoothstep(0.0f, 0.13f, t) * exp(-2.4f*t);
            float glow = pulse * exp(-dot(offset, offset) / (0.021f + t*0.23f));
            return float4(0.43f, 0.86f, 0.98f, 1) * (0.70f * glow * edge);
        }

        // Superpose the slopes before sampling the desktop. Intersecting
        // waves can reinforce or cancel out without duplicate images.
        float2 slope = float2(0);
        float focus = 0.0f;
        float amount = 0.0f;
        for (int i = 0; i < int(params.y); ++i) {
            float4 drop = drops[i];
            float elapsed = t - drop.z;
            if (elapsed <= 0.0f) continue;
            float2 p = in.uv - drop.xy;
            float distance = length(p);
            float scale = 0.42f + 0.58f * drop.w;
            float r = distance / scale;
            float age = elapsed - r * (0.78f + 0.44f*r);
            if (age <= 0.0f || r >= 1.0f) continue;
            float phase = age * (14.6f + 4.4f*age);
            float envelope = smoothstep(0.0f, 0.082f, age) * exp(-3.45f*age - 0.68f*r);
            envelope *= smoothstep(0.0f, 0.09f, r) * (1.0f - smoothstep(0.78f, 1.0f, r));
            envelope *= drop.w * (1.0f - smoothstep(1.55f, 2.14f, t));
            slope += (p / max(distance, 0.0001f)) * (sin(phase) * envelope);
            focus += envelope * cos(phase);
            amount += envelope;
        }
        float coverage = smoothstep(0.0f, 0.06f, amount) * edge;
        if (coverage <= 0.0f) return float4(0);
        slope *= min(1.0f, 0.82f / max(length(slope), 0.0001f));
        float2 bend = -0.062f * slope * edge;
        // Keep displaced samples on screen when a trough meets the top or right.
        if (bend.x > 0) bend.x *= smoothstep(0.0f, 0.055f, 1.0f - in.uv.x);
        if (bend.y < 0) bend.y *= smoothstep(0.0f, 0.055f, in.uv.y);
        float2 uv = in.uv + bend;
        float3 color = desktop.sample(linearClamp, uv).rgb;
        // A fraction of a point of dispersion, strongest at first impact.
        color.r = desktop.sample(linearClamp, uv + bend*0.027f).r;
        color.b = desktop.sample(linearClamp, uv - bend*0.027f).b;
        float light = dot(slope, float2(-0.94f, 0.34f));
        color *= exp2(0.26f * focus + 0.13f * light);
        color += float3(0.075f, 0.15f, 0.19f) * dot(slope, slope);
        return float4(saturate(color), 1) * coverage;
    }
    """
}

@MainActor
final class WaterView: MTKView {
    private let renderer: WaterRenderer
    private let pattern = DropPattern.random()
    // The completion callback only retains the immutable frame for the GPU.
    private struct InFlightFrame: @unchecked Sendable {
        let texture: CVMetalTexture
    }
    private var frameTexture: CVMetalTexture?
    private var waiting = false
    var onDrop: ((CFTimeInterval) -> Void)?
    var firstFrame: (() -> Void)?
    private var start: CFTimeInterval?
    private(set) var renderedFrames = 0

    init(frame: NSRect, renderer: WaterRenderer, waitForFrame: Bool = false) {
        waiting = waitForFrame
        self.renderer = renderer
        super.init(frame: frame, device: renderer.device)
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColorMake(0, 0, 0, 0)
        preferredFramesPerSecond = 60
        (layer as? CAMetalLayer)?.isOpaque = false
        (layer as? CAMetalLayer)?.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
    }

    required init(coder: NSCoder) { fatalError("Programmatic view only") }
    override var isOpaque: Bool { false }

    func update(_ buffer: CVPixelBuffer?) {
        frameTexture = buffer.flatMap(renderer.texture)
        if let frameTexture, CVMetalTextureGetTexture(frameTexture) != nil { waiting = false }
    }

    func playGlint() {
        waiting = false
        frameTexture = nil
        firstFrame = nil
        start = nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard !waiting, let pass = currentRenderPassDescriptor, let drawable = currentDrawable else { return }
        let now = CACurrentMediaTime()
        if start == nil {
            start = now + DewMark.fall
            onDrop?(now)
        }
        let frame = frameTexture
        guard let command = renderer.encode(into: pass, seconds: Float(max(0, now - (start ?? now))),
            background: frame.flatMap(CVMetalTextureGetTexture), pattern: pattern) else { return }
        if let frame {
            let retained = InFlightFrame(texture: frame)
            command.addCompletedHandler { _ in withExtendedLifetime(retained) {} }
        }
        command.present(drawable)
        command.commit()
        renderedFrames += 1
        if frame.flatMap(CVMetalTextureGetTexture) != nil, let ready = firstFrame {
            firstFrame = nil
            ready()
        }
        if let start, now - start > 2.16 { isPaused = true }
    }
}
