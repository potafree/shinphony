import CoreGraphics
import CoreVideo
import Foundation
import Metal
import QuartzCore
import ShinDesign

// `ScreenMetalRenderer` synchronises its mutable metric/target state with `metricsLock`, so it is safe to use
// from the dedicated Metal render queue and the main-thread offscreen (`HostRender`) snapshot path alike.
extension ScreenMetalRenderer: @unchecked Sendable {}

/// Thread-safe immutable wrapper around a decoded or synthetic `CVPixelBuffer` (`kCVPixelFormatType_32BGRA`).
public struct ScreenPixelFrame: @unchecked Sendable {
    public let pixelBuffer: CVPixelBuffer
    public let width: Int
    public let height: Int
    public let timestampMicros: Int64

    public init(pixelBuffer: CVPixelBuffer, timestampMicros: Int64 = 0) {
        self.pixelBuffer = pixelBuffer
        self.width = CVPixelBufferGetWidth(pixelBuffer)
        self.height = CVPixelBufferGetHeight(pixelBuffer)
        self.timestampMicros = timestampMicros
    }

    public func pixelARGB(x: Int, y: Int) -> UInt32? {
        guard x >= 0, y >= 0, x < width, y < height else { return nil }
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }
        let stride = CVPixelBufferGetBytesPerRow(pixelBuffer)
        let ptr = base.advanced(by: y * stride + x * 4).assumingMemoryBound(to: UInt8.self)
        return (UInt32(ptr[3]) << 24) | (UInt32(ptr[2]) << 16) | (UInt32(ptr[1]) << 8) | UInt32(ptr[0])
    }

    public static func makeSolidBGRA(
        width: Int,
        height: Int,
        argb: UInt32,
        ioSurfaceBacked: Bool = true
    ) -> ScreenPixelFrame? {
        makeBGRA(width: width, height: height, ioSurfaceBacked: ioSurfaceBacked) { base, bytesPerRow in
            let a = UInt8((argb >> 24) & 0xFF)
            let r = UInt8((argb >> 16) & 0xFF)
            let g = UInt8((argb >> 8) & 0xFF)
            let b = UInt8(argb & 0xFF)
            for y in 0..<height {
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width {
                    let offset = x * 4
                    row[offset] = b
                    row[offset + 1] = g
                    row[offset + 2] = r
                    row[offset + 3] = a
                }
            }
        }
    }

    public static func makeBGRA(
        width: Int,
        height: Int,
        ioSurfaceBacked: Bool = true,
        timestampMicros: Int64 = 0,
        fill: (UnsafeMutableRawPointer, Int) -> Void
    ) -> ScreenPixelFrame? {
        guard width > 0, height > 0 else { return nil }
        var attrs: [CFString: Any] = [
            kCVPixelBufferCGImageCompatibilityKey: true,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
            kCVPixelBufferMetalCompatibilityKey: true
        ]
        if ioSurfaceBacked {
            attrs[kCVPixelBufferIOSurfacePropertiesKey] = [:] as [CFString: Any]
        }
        var buffer: CVPixelBuffer?
        let status = CVPixelBufferCreate(
            kCFAllocatorDefault,
            width,
            height,
            kCVPixelFormatType_32BGRA,
            attrs as CFDictionary,
            &buffer
        )
        guard status == kCVReturnSuccess, let buffer else { return nil }
        CVPixelBufferLockBaseAddress(buffer, [])
        if let base = CVPixelBufferGetBaseAddress(buffer) {
            fill(base, CVPixelBufferGetBytesPerRow(buffer))
        }
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return ScreenPixelFrame(pixelBuffer: buffer, timestampMicros: timestampMicros)
    }

    /// Generates a crisp synthetic remote desktop `CVPixelBuffer` (menu bar, code window, terminal pane) for
    /// deterministic Tier A host UI renders and tests.
    public static func makeSyntheticDesktop(
        width: Int = 1280,
        height: Int = 800,
        zoomedDetail: Bool = false
    ) -> ScreenPixelFrame? {
        makeBGRA(width: width, height: height, ioSurfaceBacked: true) { base, bytesPerRow in
            func put(_ row: UnsafeMutablePointer<UInt8>, _ x: Int, _ r: UInt8, _ g: UInt8, _ b: UInt8) {
                let o = x * 4
                row[o] = b
                row[o + 1] = g
                row[o + 2] = r
                row[o + 3] = 255
            }

            let menuBarH = max(18, height / 28)
            let winLeft = width / 14
            let winRight = width - width / 14
            let winTop = menuBarH + height / 14
            let winBottom = height - height / 10
            let titleBarBottom = winTop + max(20, height / 22)
            let gutterRight = winLeft + max(36, (winRight - winLeft) / 11)
            let splitX = winLeft + ((winRight - winLeft) * 3) / 5

            for y in 0..<height {
                let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                for x in 0..<width {
                    if !zoomedDetail && y < menuBarH {
                        put(row, x, 24, 28, 34)
                        continue
                    }

                    let grad = UInt8(min(55, 22 + (y * 24) / max(1, height)))
                    var r: UInt8 = grad
                    var g: UInt8 = grad + 8
                    var b: UInt8 = grad + 18

                    let insideWin = zoomedDetail
                        ? (x >= 8 && x < width - 8 && y >= 8 && y < height - 8)
                        : (x >= winLeft && x < winRight && y >= winTop && y < winBottom)

                    if insideWin {
                        if !zoomedDetail && y < titleBarBottom {
                            r = 34; g = 37; b = 42
                            let dotY = (winTop + titleBarBottom) / 2
                            let dy = y - dotY
                            for (idx, dotRGB) in [(0, (UInt8(220), UInt8(95), UInt8(90))),
                                                  (1, (UInt8(225), UInt8(185), UInt8(85))),
                                                  (2, (UInt8(95), UInt8(195), UInt8(115)))] {
                                let dx = x - (winLeft + 18 + idx * 18)
                                if dx * dx + dy * dy <= 25 {
                                    r = dotRGB.0; g = dotRGB.1; b = dotRGB.2
                                }
                            }
                        } else {
                            let localGutter = zoomedDetail ? max(44, width / 9) : gutterRight
                            let localSplit = zoomedDetail ? (width * 2) / 3 : splitX
                            let contentTop = zoomedDetail ? 16 : titleBarBottom + 12
                            if x < localGutter {
                                r = 24; g = 26; b = 30
                            } else if x == localGutter || x == localSplit {
                                r = 54; g = 58; b = 64
                            } else if x < localSplit {
                                r = 19; g = 21; b = 24
                                let lineStep = zoomedDetail ? 22 : 16
                                let lineThickness = zoomedDetail ? 8 : 5
                                let relY = y - contentTop
                                if relY >= 0 && (relY % lineStep) < lineThickness {
                                    let lineIdx = relY / lineStep
                                    let indent = localGutter + 16 + ((lineIdx % 4) * (zoomedDetail ? 22 : 14))
                                    let span = 80 + ((lineIdx * 53) % max(60, (localSplit - localGutter) / 2))
                                    if x >= indent && x < min(localSplit - 16, indent + span) {
                                        switch lineIdx % 5 {
                                        case 0: r = 128; g = 198; b = 154
                                        case 1: r = 140; g = 170; b = 238
                                        case 2: r = 210; g = 216; b = 222
                                        case 3: r = 229; g = 200; b = 144
                                        default: r = 165; g = 175; b = 188
                                        }
                                    }
                                }
                            } else {
                                r = 15; g = 17; b = 18
                                let termStep = zoomedDetail ? 20 : 14
                                let termThick = zoomedDetail ? 7 : 4
                                let relY = y - contentTop
                                if relY >= 0 && (relY % termStep) < termThick {
                                    let lineIdx = relY / termStep
                                    let startX = localSplit + 16
                                    let promptEnd = startX + (zoomedDetail ? 24 : 14)
                                    let cmdEnd = promptEnd + 40 + ((lineIdx * 37) % max(40, (width - localSplit) / 2))
                                    if x >= startX && x < promptEnd {
                                        r = 128; g = 198; b = 154
                                    } else if x >= promptEnd + 6 && x < min(width - 24, cmdEnd) {
                                        r = 196; g = 204; b = 200
                                    }
                                }
                            }
                        }
                    }

                    if zoomedDetail && (x < 3 || x >= width - 3 || y < 3 || y >= height - 3) {
                        r = 128; g = 198; b = 154
                    }

                    put(row, x, r, g, b)
                }
            }
        }
    }
}

/// Measured Metal video pass timings.
public struct ScreenRenderMetrics: Sendable, Equatable {
    public var framesRendered: Int
    public var lastRenderMicros: Int
    public var averageRenderMicros: Int

    public init(framesRendered: Int = 0, lastRenderMicros: Int = 0, averageRenderMicros: Int = 0) {
        self.framesRendered = framesRendered
        self.lastRenderMicros = lastRenderMicros
        self.averageRenderMicros = averageRenderMicros
    }
}

/// Hardware-accelerated Metal + `CVMetalTextureCache` compositor for remote screen `CVPixelBuffer` frames.
public final class ScreenMetalRenderer {
    public let device: (any MTLDevice)?
    private let commandQueue: (any MTLCommandQueue)?
    private let pipelineState: (any MTLRenderPipelineState)?
    private var textureCache: CVMetalTextureCache?
    /// Guards `CVMetalTextureCacheCreateTextureFromImage` (serial Metal render queue) and
    /// `CVMetalTextureCacheFlush` (main-thread memory warning / window removal / offscreen snapshots) so a
    /// main-thread flush can never race live texture creation (`#855` Round 2 P1-2).
    private let cacheLock = NSLock()

    private let metricsLock = NSLock()
    private var totalRenderMicros: Int64 = 0
    private var _metrics = ScreenRenderMetrics()
    private var flushCounter = 0
    private var transientTarget: (width: Int, height: Int, texture: any MTLTexture)?
    public var metrics: ScreenRenderMetrics { metricsLock.withLock { _metrics } }

    public func resetBenchmarkCounters() {
        metricsLock.withLock {
            totalRenderMicros = 0
            _metrics = ScreenRenderMetrics()
            flushCounter = 0
        }
    }

    /// Flush the `CVMetalTextureCache` on demand (deinit / memory warning) rather than on every frame.
    public func flushTextureCache() {
        cacheLock.withLock {
            guard let cache = textureCache else { return }
            CVMetalTextureCacheFlush(cache, 0)
        }
    }

    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct QuadVertex {
        float2 position;
        float2 texCoord;
    };

    struct RasterizerData {
        float4 position [[position]];
        float2 texCoord;
    };

    vertex RasterizerData screenQuadVertex(
        uint vertexID [[vertex_id]],
        constant QuadVertex *vertices [[buffer(0)]]
    ) {
        RasterizerData out;
        out.position = float4(vertices[vertexID].position, 0.0, 1.0);
        out.texCoord = vertices[vertexID].texCoord;
        return out;
    }

    fragment float4 screenQuadFragment(
        RasterizerData in [[stage_in]],
        texture2d<float> tex [[texture(0)]]
    ) {
        constexpr sampler linearSampler(mag_filter::linear, min_filter::linear, address::clamp_to_edge);
        return tex.sample(linearSampler, in.texCoord);
    }
    """

    private final class RetainedCVTexturesBox: @unchecked Sendable {
        let textures: [CVMetalTexture]
        init(_ textures: [CVMetalTexture]) {
            self.textures = textures
        }
    }

    private struct QuadVertex {
        var position: SIMD2<Float>
        var texCoord: SIMD2<Float>
    }

    public init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice()) {
        self.device = device
        guard let device else {
            self.commandQueue = nil
            self.pipelineState = nil
            self.textureCache = nil
            return
        }
        self.commandQueue = device.makeCommandQueue()
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(kCFAllocatorDefault, nil, device, nil, &cache)
        self.textureCache = cache

        if let library = try? device.makeLibrary(source: Self.shaderSource, options: nil),
           let vertexFn = library.makeFunction(name: "screenQuadVertex"),
           let fragmentFn = library.makeFunction(name: "screenQuadFragment") {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertexFn
            descriptor.fragmentFunction = fragmentFn
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            self.pipelineState = try? device.makeRenderPipelineState(descriptor: descriptor)
        } else {
            self.pipelineState = nil
        }
    }

    /// Renders backdrop + active frame directly to a `CAMetalDrawable` on the GPU.
    public func render(
        to drawable: any CAMetalDrawable,
        viewSize: CGSize,
        scale: CGFloat,
        clearColor: ShinColor,
        frame: ScreenPixelFrame?,
        backdrop: ScreenPixelFrame?,
        region: CGRect?,
        viewport: ScreenViewport
    ) {
        guard let commandQueue,
              let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        let start = DispatchTime.now().uptimeNanoseconds
        var retainedTextures: [CVMetalTexture] = []
        encodePass(
            into: commandBuffer,
            targetTexture: drawable.texture,
            viewSize: viewSize,
            clearColor: clearColor,
            frame: frame,
            backdrop: backdrop,
            region: region,
            viewport: viewport,
            retainedCVTextures: &retainedTextures
        )
        let retainedBox = RetainedCVTexturesBox(retainedTextures)
        commandBuffer.addCompletedHandler { _ in
            _ = retainedBox.textures.count
        }
        commandBuffer.present(drawable)
        commandBuffer.commit()
        recordDuration(sinceNanoseconds: start)
        flushCacheEvery120Frames()
    }

    /// Encodes the same pipeline into a reusable offscreen target and commits without waiting for the GPU.
    /// Used by the off-main render loop's budget metrics: it measures encode/submit cost, not readback.
    @discardableResult
    public func renderTransient(
        viewSize: CGSize,
        scale: CGFloat = 1.0,
        clearColor: ShinColor,
        frame: ScreenPixelFrame?,
        backdrop: ScreenPixelFrame?,
        region: CGRect?,
        viewport: ScreenViewport
    ) -> Int {
        guard let device,
              let commandQueue,
              viewSize.width >= 1,
              viewSize.height >= 1 else { return 0 }
        let effectiveScale = max(1.0, scale)
        let pixelWidth = max(1, Int((viewSize.width * effectiveScale).rounded()))
        let pixelHeight = max(1, Int((viewSize.height * effectiveScale).rounded()))

        let target: any MTLTexture
        if let cached = metricsLock.withLock({ transientTarget }),
           cached.width == pixelWidth,
           cached.height == pixelHeight {
            target = cached.texture
        } else {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .bgra8Unorm,
                width: pixelWidth,
                height: pixelHeight,
                mipmapped: false
            )
            descriptor.usage = [.renderTarget]
            descriptor.storageMode = .private
            guard let created = device.makeTexture(descriptor: descriptor) else { return 0 }
            metricsLock.withLock { transientTarget = (pixelWidth, pixelHeight, created) }
            target = created
        }

        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return 0 }
        let start = DispatchTime.now().uptimeNanoseconds
        var retainedTextures: [CVMetalTexture] = []
        encodePass(
            into: commandBuffer,
            targetTexture: target,
            viewSize: viewSize,
            clearColor: clearColor,
            frame: frame,
            backdrop: backdrop,
            region: region,
            viewport: viewport,
            retainedCVTextures: &retainedTextures
        )
        let retainedBox = RetainedCVTexturesBox(retainedTextures)
        commandBuffer.addCompletedHandler { _ in _ = retainedBox.textures.count }
        commandBuffer.commit()
        recordDuration(sinceNanoseconds: start)
        flushCacheEvery120Frames()
        return metricsLock.withLock { _metrics.lastRenderMicros }
    }

    /// Executes the exact same Metal pipeline into an offscreen `.bgra8Unorm` texture and reads back a `CGImage`.
    public func renderOffscreenImage(
        viewSize: CGSize,
        scale: CGFloat = 1.0,
        clearColor: ShinColor,
        frame: ScreenPixelFrame?,
        backdrop: ScreenPixelFrame?,
        region: CGRect?,
        viewport: ScreenViewport
    ) -> CGImage? {
        guard let device,
              let commandQueue,
              viewSize.width >= 1,
              viewSize.height >= 1 else { return nil }
        let effectiveScale = max(1.0, scale)
        let pixelWidth = max(1, Int((viewSize.width * effectiveScale).rounded()))
        let pixelHeight = max(1, Int((viewSize.height * effectiveScale).rounded()))

        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: pixelWidth,
            height: pixelHeight,
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let target = device.makeTexture(descriptor: descriptor),
              let commandBuffer = commandQueue.makeCommandBuffer() else { return nil }

        let start = DispatchTime.now().uptimeNanoseconds
        var retainedTextures: [CVMetalTexture] = []
        encodePass(
            into: commandBuffer,
            targetTexture: target,
            viewSize: viewSize,
            clearColor: clearColor,
            frame: frame,
            backdrop: backdrop,
            region: region,
            viewport: viewport,
            retainedCVTextures: &retainedTextures
        )
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        _ = retainedTextures.count
        recordDuration(sinceNanoseconds: start)
        flushCacheEvery120Frames()

        // One allocation: the texture reads straight into the buffer the image keeps (no [UInt8] → Data copy).
        let bytesPerRow = pixelWidth * 4
        guard let storage = CFDataCreateMutable(nil, bytesPerRow * pixelHeight) else { return nil }
        CFDataSetLength(storage, bytesPerRow * pixelHeight)
        target.getBytes(
            CFDataGetMutableBytePtr(storage),
            bytesPerRow: bytesPerRow,
            from: MTLRegionMake2D(0, 0, pixelWidth, pixelHeight),
            mipmapLevel: 0
        )
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let provider = CGDataProvider(data: storage) else { return nil }
        return CGImage(
            width: pixelWidth,
            height: pixelHeight,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }

    private func encodePass(
        into commandBuffer: any MTLCommandBuffer,
        targetTexture: any MTLTexture,
        viewSize: CGSize,
        clearColor: ShinColor,
        frame: ScreenPixelFrame?,
        backdrop: ScreenPixelFrame?,
        region: CGRect?,
        viewport: ScreenViewport,
        retainedCVTextures: inout [CVMetalTexture]
    ) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = targetTexture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(
            red: clearColor.red,
            green: clearColor.green,
            blue: clearColor.blue,
            alpha: clearColor.alpha
        )

        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        defer { encoder.endEncoding() }
        guard let pipelineState, viewSize.width > 0, viewSize.height > 0 else { return }
        encoder.setRenderPipelineState(pipelineState)

        if let region, region.width > 0, region.height > 0, let backdrop {
            if let tex = makeMetalTexture(for: backdrop, retained: &retainedCVTextures) {
                drawQuad(
                    encoder: encoder,
                    texture: tex,
                    rectInView: viewport.frameRect,
                    viewSize: viewSize
                )
            }
        }

        if let frame, let tex = makeMetalTexture(for: frame, retained: &retainedCVTextures) {
            let targetRect: CGRect
            if let region, region.width > 0, region.height > 0 {
                targetRect = viewport.regionRectInView(region)
            } else {
                targetRect = viewport.frameRect
            }
            drawQuad(
                encoder: encoder,
                texture: tex,
                rectInView: targetRect,
                viewSize: viewSize
            )
        }
    }

    private func drawQuad(
        encoder: any MTLRenderCommandEncoder,
        texture: any MTLTexture,
        rectInView: CGRect,
        viewSize: CGSize
    ) {
        guard rectInView.width > 0, rectInView.height > 0 else { return }
        func ndc(_ x: CGFloat, _ y: CGFloat) -> SIMD2<Float> {
            let nx = Float((x / viewSize.width) * 2.0 - 1.0)
            let ny = Float(1.0 - (y / viewSize.height) * 2.0)
            return SIMD2<Float>(nx, ny)
        }

        let tl = ndc(rectInView.minX, rectInView.minY)
        let tr = ndc(rectInView.maxX, rectInView.minY)
        let bl = ndc(rectInView.minX, rectInView.maxY)
        let br = ndc(rectInView.maxX, rectInView.maxY)

        let vertices: [QuadVertex] = [
            QuadVertex(position: tl, texCoord: SIMD2<Float>(0, 0)),
            QuadVertex(position: bl, texCoord: SIMD2<Float>(0, 1)),
            QuadVertex(position: tr, texCoord: SIMD2<Float>(1, 0)),
            QuadVertex(position: tr, texCoord: SIMD2<Float>(1, 0)),
            QuadVertex(position: bl, texCoord: SIMD2<Float>(0, 1)),
            QuadVertex(position: br, texCoord: SIMD2<Float>(1, 1))
        ]
        vertices.withUnsafeBytes { rawBuffer in
            if let base = rawBuffer.baseAddress {
                encoder.setVertexBytes(base, length: rawBuffer.count, index: 0)
            }
        }
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)
    }

    private func makeMetalTexture(
        for pixelFrame: ScreenPixelFrame,
        retained: inout [CVMetalTexture]
    ) -> (any MTLTexture)? {
        let buffer = pixelFrame.pixelBuffer
        let w = pixelFrame.width
        let h = pixelFrame.height
        guard w > 0, h > 0 else { return nil }

        if let cache = textureCache, CVPixelBufferGetIOSurface(buffer) != nil {
            var cvTex: CVMetalTexture?
            let status: CVReturn = cacheLock.withLock {
                CVMetalTextureCacheCreateTextureFromImage(
                    kCFAllocatorDefault,
                    cache,
                    buffer,
                    nil,
                    .bgra8Unorm,
                    w,
                    h,
                    0,
                    &cvTex
                )
            }
            if status == kCVReturnSuccess, let cvTex, let mtlTex = CVMetalTextureGetTexture(cvTex) {
                retained.append(cvTex)
                return mtlTex
            }
        }

        guard let device else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm,
            width: w,
            height: h,
            mipmapped: false
        )
        desc.usage = [.shaderRead]
        desc.storageMode = .shared
        guard let fallback = device.makeTexture(descriptor: desc) else { return nil }
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        fallback.replace(
            region: MTLRegionMake2D(0, 0, w, h),
            mipmapLevel: 0,
            withBytes: base,
            bytesPerRow: CVPixelBufferGetBytesPerRow(buffer)
        )
        return fallback
    }

    private func flushCacheEvery120Frames() {
        let shouldFlush = metricsLock.withLock { () -> Bool in
            flushCounter += 1
            if flushCounter >= 120 {
                flushCounter = 0
                return true
            }
            return false
        }
        if shouldFlush { flushTextureCache() }
    }

    private func recordDuration(sinceNanoseconds start: UInt64) {
        let elapsedMicros = Int((DispatchTime.now().uptimeNanoseconds &- start) / 1_000)
        metricsLock.withLock {
            let count = _metrics.framesRendered + 1
            totalRenderMicros += Int64(elapsedMicros)
            _metrics = ScreenRenderMetrics(
                framesRendered: count,
                lastRenderMicros: elapsedMicros,
                averageRenderMicros: Int(totalRenderMicros / Int64(count))
            )
        }
    }
}
