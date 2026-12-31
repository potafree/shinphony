import CoreGraphics
import Foundation
import ScreenUI
import ShinDesign
import XCTest

final class ScreenMetalRendererTests: XCTestCase {
    func testMetalRendererPresentsCVPixelBufferOffscreenWithAccurateColors() throws {
        let renderer = ScreenMetalRenderer()
        try XCTSkipIf(renderer.device == nil, "Metal device unavailable")

        let frame = try XCTUnwrap(
            ScreenPixelFrame.makeBGRA(width: 200, height: 120) { base, bytesPerRow in
                for y in 0..<120 {
                    let row = base.advanced(by: y * bytesPerRow).assumingMemoryBound(to: UInt8.self)
                    let topHalf = y < 60
                    for x in 0..<200 {
                        let o = x * 4
                        row[o] = topHalf ? 200 : 80
                        row[o + 1] = topHalf ? 60 : 190
                        row[o + 2] = topHalf ? 25 : 40
                        row[o + 3] = 255
                    }
                }
            }
        )
        let viewport = ScreenViewport(
            viewSize: CGSize(width: 200, height: 120),
            frameSize: CGSize(width: 200, height: 120)
        )
        let cgImage = try XCTUnwrap(
            renderer.renderOffscreenImage(
                viewSize: CGSize(width: 200, height: 120),
                scale: 1.0,
                clearColor: ShinTheme.appDark.canvas,
                frame: frame,
                backdrop: nil,
                region: nil,
                viewport: viewport
            )
        )

        let topPixel = try sampleRGBA(from: cgImage, x: 100, y: 25)
        XCTAssertEqual(Int(topPixel.r), 25, accuracy: 6)
        XCTAssertEqual(Int(topPixel.g), 60, accuracy: 6)
        XCTAssertEqual(Int(topPixel.b), 200, accuracy: 6)

        let bottomPixel = try sampleRGBA(from: cgImage, x: 100, y: 95)
        XCTAssertEqual(Int(bottomPixel.r), 40, accuracy: 6)
        XCTAssertEqual(Int(bottomPixel.g), 190, accuracy: 6)
        XCTAssertEqual(Int(bottomPixel.b), 80, accuracy: 6)

        XCTAssertEqual(renderer.metrics.framesRendered, 1)
        XCTAssertGreaterThanOrEqual(renderer.metrics.lastRenderMicros, 0)
    }

    func testMetalRendererCompositesSharpZoomedRegionOverBackdropBuffer() throws {
        let renderer = ScreenMetalRenderer()
        try XCTSkipIf(renderer.device == nil, "Metal device unavailable")

        let backdrop = try XCTUnwrap(
            ScreenPixelFrame.makeSolidBGRA(width: 400, height: 200, argb: 0xFF1848C8)
        )
        let regionFrame = try XCTUnwrap(
            ScreenPixelFrame.makeSolidBGRA(width: 200, height: 100, argb: 0xFFE05528)
        )
        let regionRect = CGRect(x: 100, y: 50, width: 200, height: 100)
        let viewport = ScreenViewport(
            viewSize: CGSize(width: 400, height: 200),
            frameSize: CGSize(width: 400, height: 200)
        )

        let cgImage = try XCTUnwrap(
            renderer.renderOffscreenImage(
                viewSize: CGSize(width: 400, height: 200),
                scale: 1.0,
                clearColor: ShinTheme.appDark.canvas,
                frame: regionFrame,
                backdrop: backdrop,
                region: regionRect,
                viewport: viewport
            )
        )

        let outsidePixel = try sampleRGBA(from: cgImage, x: 30, y: 30)
        XCTAssertEqual(Int(outsidePixel.r), 0x18, accuracy: 6, "outside region shows backdrop blue")
        XCTAssertEqual(Int(outsidePixel.g), 0x48, accuracy: 6)
        XCTAssertEqual(Int(outsidePixel.b), 0xC8, accuracy: 6)

        let insidePixel = try sampleRGBA(from: cgImage, x: 200, y: 100)
        XCTAssertEqual(Int(insidePixel.r), 0xE0, accuracy: 6, "inside region shows sharp coral region")
        XCTAssertEqual(Int(insidePixel.g), 0x55, accuracy: 6)
        XCTAssertEqual(Int(insidePixel.b), 0x28, accuracy: 6)
    }

    func testMetalRenderer1440x900ThroughputAndLatencyMetrics() throws {
        let renderer = ScreenMetalRenderer()
        try XCTSkipIf(renderer.device == nil, "Metal device unavailable")

        let desktop = try XCTUnwrap(ScreenPixelFrame.makeSyntheticDesktop(width: 1440, height: 900, zoomedDetail: false))
        let region = try XCTUnwrap(ScreenPixelFrame.makeSyntheticDesktop(width: 720, height: 450, zoomedDetail: true))
        let viewport = ScreenViewport(
            viewSize: CGSize(width: 393, height: 852),
            frameSize: CGSize(width: 1440, height: 900)
        )
        for _ in 0..<10 {
            _ = renderer.renderOffscreenImage(
                viewSize: CGSize(width: 393, height: 852),
                scale: 2.0,
                clearColor: ShinTheme.appDark.canvas,
                frame: region,
                backdrop: desktop,
                region: CGRect(x: 360, y: 225, width: 720, height: 450),
                viewport: viewport
            )
        }
        XCTAssertEqual(renderer.metrics.framesRendered, 10)
        XCTAssertLessThan(renderer.metrics.averageRenderMicros, 16_667, "offscreen Metal pass stays within 60 fps budget")
        print(
            "SCREENUI_METAL_METRICS frames=\(renderer.metrics.framesRendered)"
                + " avgMicros=\(renderer.metrics.averageRenderMicros)"
                + " lastMicros=\(renderer.metrics.lastRenderMicros)"
        )
    }

    /// `#855` Round 2 P1-2: main-thread offscreen snapshots + cache flushes must not race the texture cache.
    func testMetalRendererTextureCacheFlushIsSafeDuringConcurrentRenders() throws {
        let renderer = ScreenMetalRenderer()
        try XCTSkipIf(renderer.device == nil, "Metal device unavailable")

        let frame = try XCTUnwrap(ScreenPixelFrame.makeSolidBGRA(width: 256, height: 144, argb: 0xFF204060))
        let viewport = ScreenViewport(
            viewSize: CGSize(width: 256, height: 144),
            frameSize: CGSize(width: 256, height: 144)
        )
        let group = DispatchGroup()
        for _ in 0..<16 {
            DispatchQueue.global().async(group: group) {
                _ = renderer.renderOffscreenImage(
                    viewSize: CGSize(width: 256, height: 144),
                    scale: 1.0,
                    clearColor: ShinTheme.appDark.canvas,
                    frame: frame,
                    backdrop: nil,
                    region: nil,
                    viewport: viewport
                )
            }
        }
        for _ in 0..<500 {
            renderer.flushTextureCache()
        }
        group.wait()
        XCTAssertGreaterThanOrEqual(renderer.metrics.framesRendered, 1)
    }
}

private func sampleRGBA(from image: CGImage, x: Int, y: Int) throws -> (r: UInt8, g: UInt8, b: UInt8, a: UInt8) {
    var pixel: [UInt8] = [0, 0, 0, 0]
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let ctx = CGContext(
              data: &pixel,
              width: 1,
              height: 1,
              bitsPerComponent: 8,
              bytesPerRow: 4,
              space: space,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
          ) else {
        throw ScreenTestWaitError.timedOut
    }
    ctx.draw(
        image,
        in: CGRect(x: -CGFloat(x), y: -CGFloat(image.height - 1 - y), width: CGFloat(image.width), height: CGFloat(image.height))
    )
    return (pixel[0], pixel[1], pixel[2], pixel[3])
}
