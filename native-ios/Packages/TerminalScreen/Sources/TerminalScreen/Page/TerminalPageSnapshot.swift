#if canImport(UIKit)
import CoreGraphics
import Foundation
import ImageIO
import Metal
import ObjectiveC
import TerminalRenderer
import UIKit

private nonisolated(unsafe) var snapshotCaptureContextKey: UInt8 = 0

private let snapshotScaleShader = """
#include <metal_stdlib>
using namespace metal;

struct SnapshotVaryings {
    float4 position [[position]];
    float2 uv;
};

vertex SnapshotVaryings snapshot_vertex(uint vertexID [[vertex_id]]) {
    float2 corner = float2(vertexID & 1, vertexID >> 1);
    SnapshotVaryings out;
    out.position = float4(corner.x * 2.0 - 1.0, 1.0 - corner.y * 2.0, 0.0, 1.0);
    out.uv = corner;
    return out;
}

fragment float4 snapshot_fragment(SnapshotVaryings in [[stage_in]],
                                  texture2d<float> picture [[texture(0)]],
                                  sampler linear [[sampler(0)]]) {
    return picture.sample(linear, in.uv);
}
"""

/// Metal objects reused across a page's snapshots: a full-resolution target for the
/// renderer's last frame, a capped-size target for the GPU downscale, and the sampler.
@MainActor
private final class SnapshotCaptureContext {
    let device: MTLDevice
    let pipeline: MTLRenderPipelineState?
    let sampler: MTLSamplerState?
    private var sourceTexture: MTLTexture?
    private var outputTexture: MTLTexture?

    init(renderer: TerminalRenderer) {
        device = renderer.device
        var pipeline: MTLRenderPipelineState?
        if let library = try? device.makeLibrary(source: snapshotScaleShader, options: nil),
           let vertex = library.makeFunction(name: "snapshot_vertex"),
           let fragment = library.makeFunction(name: "snapshot_fragment") {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertex
            descriptor.fragmentFunction = fragment
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try? device.makeRenderPipelineState(descriptor: descriptor)
        }
        self.pipeline = pipeline
        let samplerDescriptor = MTLSamplerDescriptor()
        samplerDescriptor.minFilter = .linear
        samplerDescriptor.magFilter = .linear
        samplerDescriptor.sAddressMode = .clampToEdge
        samplerDescriptor.tAddressMode = .clampToEdge
        sampler = device.makeSamplerState(descriptor: samplerDescriptor)
    }

    func texture(_ which: Int, width: Int, height: Int) -> MTLTexture? {
        if which == 0, let sourceTexture, sourceTexture.width == width, sourceTexture.height == height {
            return sourceTexture
        }
        if which == 1, let outputTexture, outputTexture.width == width, outputTexture.height == height {
            return outputTexture
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        if which == 0 { sourceTexture = texture } else { outputTexture = texture }
        return texture
    }
}

extension TerminalPageViewController {
    /// JPEG (quality 0.7) of the terminal view's visible content, longest side at most
    /// `maxPixelLongSide`. Returns `nil` when the view has no laid-out or non-blank content.
    /// Main thread only.
    public func captureSnapshot(maxPixelLongSide: Int = 640) -> Data? {
        let view = terminalView
        guard view.bounds.width >= 1, view.bounds.height >= 1, maxPixelLongSide >= 1 else { return nil }
        let renderer = view.renderer
        let full = renderer.cols == 0 || renderer.rows == 0
        guard let frame = try? view.controller.captureFrame(full: full) else { return nil }
        renderer.apply(frame)
        guard renderer.cols > 0, renderer.rows > 0 else { return nil }

        let rows = view.terminal.renderState.readRowsBulk()
        guard rows.contains(where: { row in row.contains(where: \.hasText) }) else { return nil }

        let metrics = renderer.fonts.metrics
        let width = renderer.cols * metrics.cellWidth
        let height = renderer.rows * metrics.cellHeight
        guard width > 0, height > 0 else { return nil }
        let longSide = max(width, height)
        let scale = min(1, Double(maxPixelLongSide) / Double(longSide))
        let targetWidth = max(1, min(maxPixelLongSide, Int((Double(width) * scale).rounded())))
        let targetHeight = max(1, min(maxPixelLongSide, Int((Double(height) * scale).rounded())))
        let context = Self.captureContext(for: self, renderer: renderer)
        let scaledDown = targetWidth != width || targetHeight != height
        let renderWidth = scaledDown ? width : targetWidth
        let renderHeight = scaledDown ? height : targetHeight
        let scalePipeline = scaledDown ? context.pipeline : nil
        let scaleSampler = scaledDown ? context.sampler : nil
        if scaledDown, scalePipeline == nil || scaleSampler == nil { return nil }
        guard let source = context.texture(0, width: renderWidth, height: renderHeight),
              let output = context.texture(1, width: targetWidth, height: targetHeight),
              let commandBuffer = renderer.commandQueue.makeCommandBuffer()
        else { return nil }

        renderer.encode(commandBuffer: commandBuffer, target: source)
        if scaledDown {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = output
            pass.colorAttachments[0].loadAction = .dontCare
            pass.colorAttachments[0].storeAction = .store
            // Once encode has added its completion handler, commit even if the scale pass fails.
            guard let pipeline = scalePipeline, let sampler = scaleSampler,
                  let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass)
            else {
                commandBuffer.commit()
                commandBuffer.waitUntilCompleted()
                return nil
            }
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentTexture(source, index: 0)
            encoder.setFragmentSamplerState(sampler, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            encoder.endEncoding()
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        guard commandBuffer.status == .completed else { return nil }
        return Self.encodeJPEG(texture: scaledDown ? output : source)
    }

    private static func captureContext(
        for page: TerminalPageViewController, renderer: TerminalRenderer
    ) -> SnapshotCaptureContext {
        if let existing = objc_getAssociatedObject(page, &snapshotCaptureContextKey)
            as? SnapshotCaptureContext, existing.device === renderer.device {
            return existing
        }
        let context = SnapshotCaptureContext(renderer: renderer)
        objc_setAssociatedObject(
            page, &snapshotCaptureContextKey, context, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return context
    }

    private static func encodeJPEG(texture: MTLTexture) -> Data? {
        let width = texture.width
        let height = texture.height
        let byteCount = width * height * 4
        guard width > 0, height > 0 else { return nil }
        let pixels = UnsafeMutableRawPointer.allocate(byteCount: byteCount, alignment: 16)
        texture.getBytes(
            pixels, bytesPerRow: width * 4,
            from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let data = Data(bytesNoCopy: pixels, count: byteCount, deallocator: .free)
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        guard let provider = CGDataProvider(data: data as CFData),
              let image = CGImage(
                  width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                  space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: bitmapInfo),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, "public.jpeg" as CFString, 1, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.7]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
#endif
