import CoreGraphics
import Foundation
import ScreenUI
import XCTest

final class ScreenGeometryTests: XCTestCase {
    func testViewportAspectFitCenteringAndCoordinateRoundTrip() {
        let viewport = ScreenViewport(
            viewSize: CGSize(width: 400, height: 800),
            frameSize: CGSize(width: 1600, height: 1000)
        )
        XCTAssertEqual(viewport.fitScale, 0.25, accuracy: 0.0001)
        XCTAssertEqual(viewport.scale, 0.25, accuracy: 0.0001)
        XCTAssertEqual(viewport.frameRect.origin.x, 0, accuracy: 0.0001)
        XCTAssertEqual(viewport.frameRect.origin.y, 275, accuracy: 0.0001)
        XCTAssertEqual(viewport.frameRect.size.width, 400, accuracy: 0.0001)
        XCTAssertEqual(viewport.frameRect.size.height, 250, accuracy: 0.0001)

        let sample = CGPoint(x: 800, y: 500)
        let inView = viewport.toView(sample)
        XCTAssertEqual(inView.x, 200, accuracy: 0.0001)
        XCTAssertEqual(inView.y, 400, accuracy: 0.0001)
        let roundTrip = viewport.toFrame(inView)
        XCTAssertEqual(roundTrip.x, sample.x, accuracy: 0.0001)
        XCTAssertEqual(roundTrip.y, sample.y, accuracy: 0.0001)

        let topLeftClamped = viewport.clampedFramePixel(for: CGPoint(x: -50, y: 10))
        XCTAssertEqual(topLeftClamped?.x, 0)
        XCTAssertEqual(topLeftClamped?.y, 0)

        let bottomRightClamped = viewport.clampedFramePixel(for: CGPoint(x: 999, y: 999))
        XCTAssertEqual(bottomRightClamped?.x, 1599)
        XCTAssertEqual(bottomRightClamped?.y, 999)
    }

    func testViewportPinchZoomPanAndElasticOverscrollSettle() {
        var viewport = ScreenViewport(
            viewSize: CGSize(width: 400, height: 250),
            frameSize: CGSize(width: 1600, height: 1000)
        )
        let focal = CGPoint(x: 200, y: 125)
        let anchorBefore = viewport.toFrame(focal)
        viewport.pinch(factor: 3.0, focal: focal)
        XCTAssertEqual(viewport.zoom, 3.0, accuracy: 0.0001)
        let anchorAfter = viewport.toFrame(focal)
        XCTAssertEqual(anchorAfter.x, anchorBefore.x, accuracy: 0.01)
        XCTAssertEqual(anchorAfter.y, anchorBefore.y, accuracy: 0.01)

        viewport.pinch(factor: 10.0, focal: focal)
        XCTAssertEqual(viewport.zoom, ScreenViewport.maxZoom, accuracy: 0.0001)

        viewport.zoomTo(2.0, anchor: .zero, at: .zero)
        viewport.pan(CGPoint(x: 100, y: 60), elastic: true)
        XCTAssertTrue(viewport.isOverscrolled)
        XCTAssertGreaterThan(viewport.overscroll.x, 0)
        XCTAssertLessThanOrEqual(viewport.overscroll.x, ScreenViewport.maxOverscroll)

        var steps = 0
        while viewport.settle(seconds: 0.05) && steps < 40 {
            steps += 1
        }
        XCTAssertFalse(viewport.isOverscrolled)
        XCTAssertEqual(viewport.overscroll, .zero)
    }

    func testRegionPolicyThresholdMarginEvenAlignmentAndHysteresis() {
        let frame = CGSize(width: 1600, height: 1000)
        XCTAssertNil(
            ScreenRegionPolicy.wantedRegion(
                zoom: 1.5,
                visible: CGRect(x: 0, y: 0, width: 1066, height: 666),
                frame: frame
            )
        )

        let wanted = ScreenRegionPolicy.wantedRegion(
            zoom: 3.0,
            visible: CGRect(x: 600, y: 400, width: 400, height: 250),
            frame: frame
        )
        XCTAssertEqual(wanted, CGRect(x: 500, y: 336, width: 600, height: 378))

        let edgeWanted = ScreenRegionPolicy.wantedRegion(
            zoom: 3.0,
            visible: CGRect(x: 0, y: 0, width: 400, height: 250),
            frame: frame
        )
        XCTAssertEqual(edgeWanted, CGRect(x: 0, y: 0, width: 500, height: 314))

        let current = CGRect(x: 500, y: 336, width: 600, height: 378)
        let smallPan = ScreenRegionPolicy.wantedRegion(
            zoom: 3.0,
            visible: CGRect(x: 620, y: 410, width: 400, height: 250),
            frame: frame,
            current: current
        )
        XCTAssertEqual(smallPan, current)

        let largePan = ScreenRegionPolicy.wantedRegion(
            zoom: 3.0,
            visible: CGRect(x: 900, y: 410, width: 400, height: 250),
            frame: frame,
            current: current
        )
        XCTAssertNotEqual(largePan, current)

        let deeperZoom = ScreenRegionPolicy.wantedRegion(
            zoom: 8.0,
            visible: CGRect(x: 700, y: 450, width: 150, height: 90),
            frame: frame,
            current: current
        )
        XCTAssertNotEqual(deeperZoom, current)
    }

    func testRegionAndCursorHotspotMappingAndHUDMenuBarClearance() {
        var viewport = ScreenViewport(
            viewSize: CGSize(width: 400, height: 250),
            frameSize: CGSize(width: 1600, height: 1000)
        )
        viewport.zoomTo(2.0, anchor: CGPoint(x: 800, y: 500), at: CGPoint(x: 200, y: 125))

        let region = CGRect(x: 400, y: 250, width: 800, height: 500)
        let regionInView = viewport.regionRectInView(region)
        XCTAssertEqual(regionInView, CGRect(x: 0, y: 0, width: 400, height: 250))

        let arrowCursor = ScreenCursorState(x: 800, y: 500, isVisible: true, shape: nil)
        let arrowRect = viewport.cursorFrameInView(cursor: arrowCursor, pointerScale: 1.5)
        XCTAssertEqual(arrowRect.origin.x, 200, accuracy: 0.01)
        XCTAssertEqual(arrowRect.origin.y, 125, accuracy: 0.01)
        XCTAssertEqual(arrowRect.size.width, 21, accuracy: 0.01)
        XCTAssertEqual(arrowRect.size.height, 31.5, accuracy: 0.01)

        let customShape = ScreenCursorShape(pngData: Data([0x89, 0x50]), hotX: 10, hotY: 16, width: 32, height: 32)
        let customCursor = ScreenCursorState(x: 800, y: 500, isVisible: true, shape: customShape)
        let customRect = viewport.cursorFrameInView(cursor: customCursor)
        let hotspotInView = viewport.toView(CGPoint(x: 800, y: 500))
        XCTAssertEqual(customRect.origin.x + CGFloat(customShape.hotX) * viewport.scale, hotspotInView.x, accuracy: 0.01)
        XCTAssertEqual(customRect.origin.y + CGFloat(customShape.hotY) * viewport.scale, hotspotInView.y, accuracy: 0.01)
        XCTAssertEqual(customRect.size.width, CGFloat(customShape.width) * viewport.scale, accuracy: 0.01)
        XCTAssertEqual(customRect.size.height, CGFloat(customShape.height) * viewport.scale, accuracy: 0.01)

        let fullBleedPicture = CGRect(x: 0, y: 0, width: 400, height: 250)
        let hud = ScreenHUDPlacement.position(
            viewSize: CGSize(width: 400, height: 250),
            pictureRect: fullBleedPicture,
            pillSize: CGSize(width: 120, height: 32),
            gap: 8
        )
        XCTAssertTrue(hud.overPicture)
        XCTAssertGreaterThanOrEqual(hud.origin.y, fullBleedPicture.height * ScreenHUDPlacement.macMenuBarShare + 8)
    }
    /// L1-B (iter-20261221-131): view point → frame pixel → host cursor → view round-trips across the shipped
    /// viewport shapes, zoom levels and an active zoomed Region.
    func testDirectTouchAndTrackpadCoordinateRoundTripAcrossZoomAndRegion() {
        let shapes: [(name: String, view: CGSize, frame: CGSize)] = [
            ("iphone-16x10-letterbox", CGSize(width: 393, height: 852), CGSize(width: 1440, height: 900)),
            ("ipad-4x3", CGSize(width: 1024, height: 768), CGSize(width: 1600, height: 1000)),
            ("duo-half-width", CGSize(width: 540, height: 720), CGSize(width: 1920, height: 1200)),
            ("landscape-16x9", CGSize(width: 852, height: 393), CGSize(width: 1920, height: 1080)),
        ]
        var worstPixel = 0
        var worstPoint: CGFloat = 0
        var samples = 0
        for shape in shapes {
            for zoom in [CGFloat(1.0), 1.75, 3.0, 5.0] {
                var viewport = ScreenViewport(viewSize: shape.view, frameSize: shape.frame)
                let center = CGPoint(x: shape.view.width / 2, y: shape.view.height / 2)
                viewport.zoomTo(zoom, anchor: CGPoint(x: shape.frame.width * 0.62, y: shape.frame.height * 0.41), at: center)
                XCTAssertEqual(viewport.zoom, zoom, accuracy: 0.0001, "\(shape.name) zoom")
                let visible = viewport.visibleFrameRect
                XCTAssertGreaterThan(visible.width, 0, shape.name)

                // Direct touch: a view point maps to a frame pixel whose centre maps back within 0.5 frame px.
                for fx in stride(from: 0.05, through: 0.95, by: 0.15) {
                    for fy in stride(from: 0.05, through: 0.95, by: 0.15) {
                        let viewPoint = CGPoint(
                            x: viewport.frameRect.minX + viewport.frameRect.width * fx,
                            y: viewport.frameRect.minY + viewport.frameRect.height * fy
                        )
                        let continuous = viewport.toView(viewport.toFrame(viewPoint))
                        worstPoint = max(worstPoint, abs(continuous.x - viewPoint.x), abs(continuous.y - viewPoint.y))
                        guard let pixel = viewport.clampedFramePixel(for: viewPoint) else {
                            XCTFail("\(shape.name) no pixel"); continue
                        }
                        // Host cursor at that pixel → drawn tip in the view → the same pixel again.
                        let tip = viewport.cursorFrameInView(
                            cursor: ScreenCursorState(x: pixel.x, y: pixel.y, isVisible: true)
                        ).origin
                        let tipPixel = viewport.clampedFramePixel(for: tip)
                        let back = viewport.toFrame(viewPoint)
                        worstPixel = max(worstPixel, abs(pixel.x - Int(back.x.rounded())), abs(pixel.y - Int(back.y.rounded())))
                        if let tipPixel {
                            worstPixel = max(worstPixel, abs(tipPixel.x - pixel.x), abs(tipPixel.y - pixel.y))
                        }
                        samples += 1
                    }
                }

                // Active zoomed Region: the region's corners land where the full-picture mapping puts them.
                if let region = ScreenRegionPolicy.wantedRegion(zoom: zoom, visible: visible, frame: shape.frame) {
                    let inView = viewport.regionRectInView(region)
                    let topLeft = viewport.toFrame(inView.origin)
                    let bottomRight = viewport.toFrame(CGPoint(x: inView.maxX, y: inView.maxY))
                    XCTAssertEqual(topLeft.x, region.minX, accuracy: 0.5, "\(shape.name) \(zoom)x region x")
                    XCTAssertEqual(topLeft.y, region.minY, accuracy: 0.5, "\(shape.name) \(zoom)x region y")
                    XCTAssertEqual(bottomRight.x, region.maxX, accuracy: 0.5, "\(shape.name) \(zoom)x region maxX")
                    XCTAssertEqual(bottomRight.y, region.maxY, accuracy: 0.5, "\(shape.name) \(zoom)x region maxY")
                    XCTAssertTrue(region.contains(visible), "\(shape.name) \(zoom)x region covers the visible part")
                }
            }
        }
        print("SCREEN_GEOMETRY_ROUNDTRIP samples=\(samples) worstPixel=\(worstPixel) worstPoint=\(worstPoint)")
        XCTAssertLessThanOrEqual(worstPixel, 1, "<= 1 frame pixel")
        XCTAssertLessThanOrEqual(worstPoint, 0.5, "<= 0.5 pt in view")
    }
}
