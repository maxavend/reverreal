import MetalKit
import SwiftUI

/// Native watercolor preview. The display clock is independent of inference events.
struct WatercolorPreview: NSViewRepresentable {
    static var available: Bool { WatercolorSurface.pipeline != nil && WatercolorSurface.mixPipeline != nil }

    var preview: CGImage?
    var final: CGImage?
    var progress: Double?
    var startedAt: Date
    var finishBegan: Date?
    var animates: Bool
    var reduceMotion: Bool
    @Environment(\.colorScheme) private var colorScheme

    func makeNSView(context: Context) -> WatercolorSurface { WatercolorSurface() }

    func updateNSView(_ view: WatercolorSurface, context: Context) {
        view.update(preview: preview, final: final, progress: progress, startedAt: startedAt,
                    finishBegan: finishBegan, animates: animates, reduced: reduceMotion, dark: colorScheme == .dark)
    }

    static func dismantleNSView(_ view: WatercolorSurface, coordinator: ()) { view.isPaused = true }
}

@MainActor
final class WatercolorSurface: MTKView {
    static let gpu = MTLCreateSystemDefaultDevice()
    static let revealDuration = 2.8
    static let colorDuration = 1.8
    static let firstColorDuration = 2.6
    private static let library = try? gpu?.makeLibrary(source: watercolorSource, options: nil)
    static let pipeline = makePipeline("watercolor", format: .bgra8Unorm)
    static let mixPipeline = makePipeline("mixPigment", format: .rgba16Float)

    private static func makePipeline(_ name: String, format: MTLPixelFormat) -> MTLRenderPipelineState? {
        guard let gpu, let library else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "paperVertex")
        descriptor.fragmentFunction = library.makeFunction(name: name)
        descriptor.colorAttachments[0].pixelFormat = format
        return try? gpu.makeRenderPipelineState(descriptor: descriptor)
    }

    private let queue = gpu?.makeCommandQueue()
    private var pigment = PigmentMix()
    private var blank: MTLTexture?
    private var lastImage: CGImage?
    private var samplingFrom = 0.0
    private var samplingTo = 0.0
    private var sampleTime = 0.0
    private var firstFrameTime: Double?
    private var start = Date.now
    private var finish: Date?
    private var reduced = false
    private var dark = true

    init() {
        super.init(frame: .zero, device: Self.gpu)
        colorPixelFormat = .bgra8Unorm
        colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer?.isOpaque = false
        clearColor = MTLClearColorMake(0, 0, 0, 0)
        preferredFramesPerSecond = 60
        isPaused = true
        enableSetNeedsDisplay = false
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        blank = device?.makeTexture(descriptor: descriptor)
        var zero: UInt32 = 0
        blank?.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &zero, bytesPerRow: 4)
    }

    required init(coder: NSCoder) { fatalError("Use init()") }
    override var isOpaque: Bool { false }

    private func fraction(at time: Double) -> Double {
        let t = min(1, max(0, (time-sampleTime)/0.9))
        return samplingFrom + (samplingTo-samplingFrom)*t*t*(3-2*t)
    }

    func update(preview: CGImage?, final: CGImage?, progress: Double?, startedAt: Date, finishBegan: Date?,
                animates: Bool, reduced: Bool, dark: Bool) {
        self.start = startedAt
        self.finish = finishBegan
        self.reduced = reduced
        self.dark = dark
        let now = CACurrentMediaTime()
        if let progress, progress.isFinite, progress != samplingTo {
            samplingFrom = fraction(at: now)
            samplingTo = min(1, max(0, progress))
            sampleTime = now
        }
        if let image = final ?? preview, lastImage !== image, let device,
           let texture = Self.texture(for: image, device: device) {
            guard let queue, let mix = Self.mixPipeline,
                  pigment.retarget(texture, at: now, queue: queue, pipeline: mix) else { return }
            lastImage = image
            if firstFrameTime == nil { firstFrameTime = now }
        }
        // The model samples on this same GPU for minutes. The pigment drifts slowly, so 30 fps
        // looks the same while it waits and leaves the GPU and the heat budget to inference.
        // The short reveal returns to the full rate.
        preferredFramesPerSecond = finishBegan == nil ? 30 : 60
        isPaused = !animates
        if isPaused { draw() }
    }

    // ImageIO thumbnails and engine previews can have different channel order and
    // color spaces. Normalize once on arrival, including the final photograph.
    static func texture(for image: CGImage, device: MTLDevice) -> MTLTexture? {
        let scale = min(1, 1024 / Double(max(image.width, image.height)))
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        let stride = width * 4
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: stride, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                          CGBitmapInfo.byteOrder32Big.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                                                                  width: width, height: height, mipmapped: false)
        guard let texture = device.makeTexture(descriptor: descriptor), let bytes = context.data else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: stride)
        return texture
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let pipeline = Self.pipeline, let drawable = currentDrawable, let descriptor = currentRenderPassDescriptor,
              let buffer = queue?.makeCommandBuffer(), let encoder = buffer.makeRenderCommandEncoder(descriptor: descriptor)
        else { return }
        let now = CACurrentMediaTime()
        let phase = finish.map { min(1, max(0, -$0.timeIntervalSinceNow / Self.revealDuration)) } ?? 0
        let incoming = firstFrameTime.map { reduced ? 1 : min(1, (now-$0)/Self.firstColorDuration) } ?? 0
        var motion = SIMD4<Float>(Float(reduced ? 4 : max(0, -start.timeIntervalSinceNow)),
                                  Float(reduced ? samplingTo : fraction(at: now)), Float(incoming), Float(phase))
        var surface = SIMD4<Float>(Float(drawableSize.width), Float(drawableSize.height),
                                   reduced ? 1 : pigment.amount(at: now), dark ? 1 : 0)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&motion, length: MemoryLayout.size(ofValue: motion), index: 0)
        encoder.setFragmentBytes(&surface, length: MemoryLayout.size(ofValue: surface), index: 1)
        encoder.setFragmentTexture(pigment.source ?? blank, index: 0)
        encoder.setFragmentTexture(pigment.target ?? blank, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        buffer.present(drawable)
        buffer.commit()
    }
}

/// Hold the currently visible mix when a new preview interrupts a dissolve.
/// The small offscreen pass is needed only on overlapping preview events.
@MainActor
struct PigmentMix {
    private(set) var source: MTLTexture?
    private(set) var target: MTLTexture?
    private var changedAt = 0.0

    func amount(at time: Double) -> Float {
        let t = Float(min(1, max(0, (time - changedAt) / WatercolorSurface.colorDuration)))
        return t * t * (3 - 2 * t)
    }

    mutating func retarget(_ next: MTLTexture, at time: Double, queue: MTLCommandQueue,
                           pipeline: MTLRenderPipelineState) -> Bool {
        var amount = amount(at: time)
        if let source, let target, source !== target, amount < 1 {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float,
                width: target.width, height: target.height, mipmapped: false)
            descriptor.usage = [.shaderRead, .renderTarget]
            descriptor.storageMode = .private
            guard let mixed = queue.device.makeTexture(descriptor: descriptor),
                  let command = queue.makeCommandBuffer() else { return false }
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = mixed
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return false }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(source, index: 0)
            encoder.setFragmentTexture(target, index: 1)
            encoder.setFragmentBytes(&amount, length: MemoryLayout<Float>.size, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            command.commit()
            self.source = mixed
        } else {
            source = target ?? next
        }
        target = next
        changedAt = time
        return true
    }
}

// Compiled once per process. The draw pass only changes uniforms and texture references.
let watercolorSource = """
#include <metal_stdlib>
using namespace metal;
struct Vertex { float4 position [[position]]; float2 uv; };
vertex Vertex paperVertex(uint id [[vertex_id]]) {
    float2 uv = float2((id << 1) & 2, id & 2);
    return {float4(uv.x*2-1, 1-uv.y*2, 0, 1), uv};
}
fragment half4 mixPigment(Vertex v [[stage_in]], texture2d<float> a [[texture(0)]],
                        texture2d<float> b [[texture(1)]], constant float &amount [[buffer(0)]]) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    return half4(mix(a.sample(s,v.uv), b.sample(s,v.uv), amount));
}
float hashPaper(float2 p) {
    float3 t = fract(float3(p.xyx) * .1031);
    t += dot(t,t.yzx+33.33);
    return fract((t.x+t.y)*t.z);
}
float noisePaper(float2 xy) {
    float2 cell=floor(xy), f=fract(xy);
    f=f*f*(3.-2.*f);
    return mix(mix(hashPaper(cell),hashPaper(cell+float2(1,0)),f.x),
               mix(hashPaper(cell+float2(0,1)),hashPaper(cell+1.),f.x),f.y);
}
float joinPools(float a, float b, float k) {
    float h=max(k-abs(a-b),0.)/k;
    return min(a,b)-h*h*k*.25;
}
fragment half4 watercolor(Vertex v [[stage_in]], constant float4 &motion [[buffer(0)]],
                          constant float4 &surface [[buffer(1)]],
                          texture2d<float> older [[texture(0)]], texture2d<float> newer [[texture(1)]]) {
    constexpr sampler inkSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    float time=motion.x, progress=motion.y;
    float colorIn=smoothstep(0.,1.,motion.z), finish=smoothstep(0.,1.,motion.w);
    float2 uv=v.uv, q=(uv-.5)*2.;
    float2 aspect=surface.xy/min(surface.x,surface.y);
    q*=sqrt(aspect);
    float2 flow=float2(sin(time*.51+q.y*3.),cos(time*.39+q.x*4.));
    float2 warp=float2(noisePaper(q*3.1+flow*.38),noisePaper(q*3.5+3.+flow*.33))-.5;
    float2 wet=q+.26*warp+.024*flow;
    float idle=.13+.11*(1.-exp(-time*.53));
    float reach=mix(idle,.30+.65*pow(progress,1.22),colorIn);
    // No rectangular distance field. Multiple advancing pools meet individual sides
    // at different times; only the finished wash needs to cover the farthest corner.
    reach=mix(reach,length(sqrt(aspect))+.59,finish);
    float2 a=float2(-.19+.055*sin(time*.37),-.12);
    float2 b=float2(.23,.09+.075*sin(time*.28));
    float edge=length(wet-float2(.03,-.08)*reach)-.82*reach;
    edge=joinPools(edge,length(wet-a*reach*2.)-.56*reach,.15*reach);
    edge=joinPools(edge,length(wet-b*reach*1.9)-.49*reach,.16*reach);
    float tooth=noisePaper(q*24.+warp)-.5;
    edge += .055*tooth + .013*(noisePaper(q*78.)-.5);
    float coverage=1.-smoothstep(-.024,.024,edge);
    if (coverage<.0005) return half4(0);
    float inside=max(0.,-edge);
    float tide=exp(-55.*abs(edge+.016));
    float pool=noisePaper(wet*4.7+flow*.44);
    float bloom=noisePaper(wet*10.+pool*2.+flow*.55);
    float grain=hashPaper(floor(v.position.xy));
    float detailing=colorIn*smoothstep(.05,.90,progress)*smoothstep(.0,.42,inside);
    float2 bleed=(warp*.055 + flow*.008)*(1.-detailing)*(1.-finish);
    float2 sampleUV=uv+bleed;
    float blend=surface.z;
    float3 rgb=mix(older.sample(inkSampler,sampleUV).rgb,newer.sample(inkSampler,sampleUV).rgb,blend);
    float lum=dot(rgb,float3(.21,.72,.07));
    float3 pigment=mix(float3(lum),rgb,1.38);
    float3 clearInk=mix(float3(.33,.30,.29),float3(.71,.74,.75),surface.w);
    pigment=mix(clearInk,pigment,colorIn);
    float water=(.16+.22*pool+.10*bloom)*(1.-.65*detailing);
    pigment=mix(pigment,float3(.91,.90,.86),water);
    pigment*=1.-.20*tide-.13*(1.-smoothstep(.0,.19,abs(bloom-.51)));
    pigment+=(grain-.5)*.052;
    float density=mix(.30+.40*pool+.16*bloom+.10*tide,.94,detailing);
    float exact=smoothstep(.22,1.,motion.w);
    float3 sharp=mix(older.sample(inkSampler,uv).rgb,newer.sample(inkSampler,uv).rgb,blend);
    pigment=mix(pigment,sharp,exact);
    float alpha=coverage*mix(density,1.,exact)*smoothstep(.0,.55,time);
    return half4(half3(saturate(pigment)*alpha),half(alpha));
}
"""
