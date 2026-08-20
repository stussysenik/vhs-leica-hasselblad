import Metal
import MetalKit
import CoreVideo
import CoreMedia
import QuartzCore

// Drives the whole pass graph each display tick:
//   camera BGRA (or test card)
//     -> k_linearize -> linearTex (full res, rgba16f)
//     -> k_highlights -> hlA (1/4 res) -> k_blur_h/v -> blurred hlA
//     -> [ccd] k_smear -> smearTex
//     -> k_lens -> lensTex
//     -> medium kernel (k_film / k_vhs / k_ccd) -> outTex (aspect-exact, bgra8)
//     -> k_present -> drawable (aspect fit)
// Recording and photo capture both tap outTex, so what you see is what lands.

final class Renderer: NSObject, MTKViewDelegate {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private var pipelines: [String: MTLComputePipelineState] = [:]
    private var textureCache: CVMetalTextureCache?

    // frame source (fed from the capture queue)
    private let sourceLock = NSLock()
    private var latestPixelBuffer: CVPixelBuffer?
    private var latestPTS = CMTime.invalid

    // controls (main thread writes, render thread reads — tearing is harmless)
    var instrument: Instrument
    var exposureEV: Float = 0
    var videoMode = true
    var useTestCard = false
    weak var recorder: Recorder?
    private var photoHandler: ((CGImage) -> Void)?
    private let photoLock = NSLock()

    private var frameIndex: Float = 0
    private let epoch = CACurrentMediaTime()

    private var linearTex: MTLTexture?
    private var lensTex: MTLTexture?
    private var hlA: MTLTexture?
    private var hlB: MTLTexture?
    private var smearTex: MTLTexture?
    private var outTex: MTLTexture?
    private var allocatedSrc = SIMD2<Int>(0, 0)
    private var allocatedAspect = SIMD2<Float>(0, 0)

    init?(instrument: Instrument) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }
        self.device = device
        self.queue = queue
        self.instrument = instrument
        super.init()
        for name in ["k_linearize", "k_highlights", "k_blur_h", "k_blur_v",
                     "k_lens", "k_film", "k_vhs", "k_ccd", "k_smear", "k_present"] {
            guard let fn = library.makeFunction(name: name),
                  let ps = try? device.makeComputePipelineState(function: fn) else { return nil }
            pipelines[name] = ps
        }
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &textureCache)
    }

    // MARK: - Inputs

    func ingest(pixelBuffer: CVPixelBuffer, pts: CMTime) {
        sourceLock.lock()
        latestPixelBuffer = pixelBuffer
        latestPTS = pts
        sourceLock.unlock()
    }

    func requestPhoto(_ handler: @escaping (CGImage) -> Void) {
        photoLock.lock()
        photoHandler = handler
        photoLock.unlock()
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let drawable = view.currentDrawable else { return }

        sourceLock.lock()
        let pb = latestPixelBuffer
        let pts = latestPTS
        sourceLock.unlock()

        var srcTexture: MTLTexture?
        var cvTextureRef: CVMetalTexture?
        var srcW = 1080, srcH = 1920
        if let pb, let cache = textureCache, !useTestCard {
            srcW = CVPixelBufferGetWidth(pb)
            srcH = CVPixelBufferGetHeight(pb)
            CVMetalTextureCacheCreateTextureFromImage(kCFAllocatorDefault, cache, pb, nil,
                                                      .bgra8Unorm, srcW, srcH, 0, &cvTextureRef)
            if let ref = cvTextureRef { srcTexture = CVMetalTextureGetTexture(ref) }
        }
        let testCard = srcTexture == nil

        ensureTextures(srcW: srcW, srcH: srcH)
        guard let linearTex, let lensTex, let hlA, let hlB, let smearTex, let outTex,
              let cmd = queue.makeCommandBuffer() else { return }

        let time = Float(CACurrentMediaTime() - epoch)
        frameIndex += 1
        let seed = frameIndex.truncatingRemainder(dividingBy: 1024) + 0.5
        let lensProfile = instrument.lens

        // 1. linearize (or synthesize the test card)
        var u0 = SIMD4<Float>(exp2(exposureEV), testCard ? 1 : 0, time, seed)
        dispatch(cmd, "k_linearize", textures: [srcTexture ?? linearTex, linearTex], bytes: &u0)

        // 2. highlights at quarter res, then separable blur
        var hlU = SIMD4<Float>(lensProfile.glowThreshold, 0.5, 0, 0)
        dispatch(cmd, "k_highlights", textures: [linearTex, hlA], bytes: &hlU)
        var blurU = SIMD4<Float>(lensProfile.glowSigma, 0, 0, 0)
        dispatch(cmd, "k_blur_h", textures: [hlA, hlB], bytes: &blurU)
        dispatch(cmd, "k_blur_v", textures: [hlB, hlA], bytes: &blurU)

        // 3. lens character
        var lensParams = ParamBridge.lens(lensProfile)
        dispatch(cmd, "k_lens", textures: [linearTex, hlA, lensTex], bytes: &lensParams)

        // 4. medium
        switch instrument.medium {
        case .film(let stock):
            var p = ParamBridge.film(stock, instrument: instrument, time: time,
                                     seed: seed, outHeight: Float(outTex.height),
                                     videoMode: videoMode)
            dispatch(cmd, "k_film", textures: [lensTex, hlA, outTex], bytes: &p)
        case .tape(let deck):
            var p = ParamBridge.tape(deck, time: time, seed: seed, outHeight: Float(outTex.height))
            dispatch(cmd, "k_vhs", textures: [lensTex, outTex], bytes: &p)
        case .ccd(let cam):
            var smearU = SIMD4<Float>(cam.smearReach, 0, 0, 0)
            dispatch(cmd, "k_smear", textures: [hlA, smearTex], bytes: &smearU)
            var p = ParamBridge.ccd(cam, time: time, seed: seed)
            dispatch(cmd, "k_ccd", textures: [lensTex, smearTex, outTex], bytes: &p)
        }

        // 5. present
        dispatchNoBytes(cmd, "k_present", textures: [outTex, drawable.texture])

        // recording tap
        if let recorder, recorder.isRecording, pts.isValid {
            recorder.appendVideo(texture: outTex, pts: pts, commandBuffer: cmd)
        }

        // photo tap
        photoLock.lock()
        let handler = photoHandler
        photoHandler = nil
        photoLock.unlock()
        if let handler {
            let tex = outTex
            cmd.addCompletedHandler { _ in
                if let image = Renderer.makeCGImage(from: tex) {
                    DispatchQueue.main.async { handler(image) }
                }
            }
        }

        // keep the CV texture alive until the GPU is done with it
        if let ref = cvTextureRef {
            cmd.addCompletedHandler { _ in _ = ref }
        }

        cmd.present(drawable)
        cmd.commit()
    }

    // MARK: - Internals

    private func ensureTextures(srcW: Int, srcH: Int) {
        let aspect = SIMD2<Float>(instrument.aspectW, instrument.aspectH)
        if allocatedSrc == SIMD2(srcW, srcH) && allocatedAspect == aspect { return }
        allocatedSrc = SIMD2(srcW, srcH)
        allocatedAspect = aspect

        linearTex = makeTexture(w: srcW, h: srcH, format: .rgba16Float)
        lensTex = makeTexture(w: srcW, h: srcH, format: .rgba16Float)
        hlA = makeTexture(w: max(srcW / 4, 1), h: max(srcH / 4, 1), format: .rgba16Float)
        hlB = makeTexture(w: max(srcW / 4, 1), h: max(srcH / 4, 1), format: .rgba16Float)
        smearTex = makeTexture(w: max(srcW / 4, 1), h: max(srcH / 4, 1), format: .rgba16Float)

        let size = Renderer.outputSize(srcW: srcW, srcH: srcH, aspectW: aspect.x, aspectH: aspect.y)
        outTex = makeTexture(w: size.width, h: size.height, format: .bgra8Unorm, shared: true)
    }

    // Portrait: the short side is the width; the long dimension follows the format.
    static func outputSize(srcW: Int, srcH: Int, aspectW: Float, aspectH: Float) -> (width: Int, height: Int) {
        let longSide = min(Int(Float(srcW) * aspectW / aspectH), srcH)
        // keep encoder-friendly even dimensions
        return (srcW & ~1, longSide & ~1)
    }

    private func makeTexture(w: Int, h: Int, format: MTLPixelFormat, shared: Bool = false) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
        d.usage = [.shaderRead, .shaderWrite]
        d.storageMode = shared ? .shared : .private
        return device.makeTexture(descriptor: d)
    }

    private func dispatch<T>(_ cmd: MTLCommandBuffer, _ name: String,
                             textures: [MTLTexture], bytes: inout T) {
        guard let ps = pipelines[name], let enc = cmd.makeComputeCommandEncoder() else { return }
        enc.setComputePipelineState(ps)
        for (i, t) in textures.enumerated() { enc.setTexture(t, index: i) }
        withUnsafeBytes(of: &bytes) { raw in
            enc.setBytes(raw.baseAddress!, length: raw.count, index: 0)
        }
        dispatchGrid(enc, ps, target: textures.last!)
        enc.endEncoding()
    }

    private func dispatchNoBytes(_ cmd: MTLCommandBuffer, _ name: String, textures: [MTLTexture]) {
        guard let ps = pipelines[name], let enc = cmd.makeComputeCommandEncoder() else { return }
        enc.setComputePipelineState(ps)
        for (i, t) in textures.enumerated() { enc.setTexture(t, index: i) }
        dispatchGrid(enc, ps, target: textures.last!)
        enc.endEncoding()
    }

    private func dispatchGrid(_ enc: MTLComputeCommandEncoder, _ ps: MTLComputePipelineState, target: MTLTexture) {
        let tg = MTLSize(width: 16, height: 16, depth: 1)
        let grid = MTLSize(width: (target.width + 15) / 16, height: (target.height + 15) / 16, depth: 1)
        enc.dispatchThreadgroups(grid, threadsPerThreadgroup: tg)
    }

    static func makeCGImage(from texture: MTLTexture) -> CGImage? {
        let w = texture.width, h = texture.height
        let bytesPerRow = w * 4
        var data = Data(count: bytesPerRow * h)
        data.withUnsafeMutableBytes { raw in
            guard let base = raw.baseAddress else { return }
            texture.getBytes(base, bytesPerRow: bytesPerRow,
                             from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        }
        let cs = CGColorSpaceCreateDeviceRGB()
        let info: CGBitmapInfo = [.byteOrder32Little, CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue)]
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: cs, bitmapInfo: info,
                       provider: provider, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)
    }
}
