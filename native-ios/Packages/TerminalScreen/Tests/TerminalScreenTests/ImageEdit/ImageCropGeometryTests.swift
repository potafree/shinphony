import CoreGraphics
import XCTest
@testable import TerminalScreen

/// F6b (#758): the crop frame geometry, ported from the Dart
/// `flutter_test/screenshot_crop_test.dart` ("crop frame geometry" group).
/// The rotation cases are not ported: the native editor does not rotate.
final class ImageCropGeometryTests: XCTestCase {
    private func ltrb(_ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ b: CGFloat) -> CGRect {
        CGRect(x: l, y: t, width: r - l, height: b - t)
    }

    func testHandlesTakeCornersFirstThenEdgesThenTheInside() {
        let frame = CGRect(x: 10, y: 20, width: 100, height: 200)
        XCTAssertEqual(ImageCropGeometry.handle(at: CGPoint(x: 12, y: 22), frame: frame), .topLeft)
        XCTAssertEqual(ImageCropGeometry.handle(at: CGPoint(x: 108, y: 218), frame: frame), .bottomRight)
        XCTAssertEqual(ImageCropGeometry.handle(at: CGPoint(x: 12, y: 120), frame: frame), .left)
        XCTAssertEqual(ImageCropGeometry.handle(at: CGPoint(x: 60, y: 22), frame: frame), .top)
        XCTAssertEqual(ImageCropGeometry.handle(at: CGPoint(x: 60, y: 120), frame: frame), .move)
        XCTAssertNil(ImageCropGeometry.handle(at: CGPoint(x: 60, y: -30), frame: frame))
        XCTAssertNil(ImageCropGeometry.handle(at: CGPoint(x: -40, y: 120), frame: frame))
    }

    func testCornerAndEdgeDragsClampToTheFortyFourPointMinimumAndThePhoto() {
        let bounds = CGSize(width: 300, height: 400)
        let rect = ltrb(50, 60, 250, 300)
        func drag(_ handle: ImageCropHandle, _ dx: CGFloat, _ dy: CGFloat) -> CGRect {
            ImageCropGeometry.resize(rect, handle: handle, delta: CGPoint(x: dx, y: dy), bounds: bounds)
        }
        XCTAssertEqual(drag(.topLeft, -20, -20), ltrb(30, 40, 250, 300))
        XCTAssertEqual(drag(.topLeft, 400, 400), ltrb(206, 256, 250, 300), "never thinner than 44 pt")
        XCTAssertEqual(drag(.right, 200, 0), ltrb(50, 60, 300, 300))
        XCTAssertEqual(drag(.top, 0, -100), ltrb(50, 0, 250, 300))
        XCTAssertEqual(drag(.bottomLeft, 80, -80), ltrb(130, 60, 250, 220))
    }

    func testMovingTheFrameKeepsItsSizeAndStaysInsideThePhoto() {
        let bounds = CGSize(width: 300, height: 400)
        let rect = ltrb(50, 60, 250, 300)
        func move(_ dx: CGFloat, _ dy: CGFloat) -> CGRect {
            ImageCropGeometry.resize(rect, handle: .move, delta: CGPoint(x: dx, y: dy), bounds: bounds)
        }
        XCTAssertEqual(move(20, -20), ltrb(70, 40, 270, 280))
        XCTAssertEqual(move(-200, -200), ltrb(0, 0, 200, 240))
        XCTAssertEqual(move(200, 400), ltrb(100, 160, 300, 400))
    }

    func testAFrameOnASmallPhotoMayBeThinnerThanTheMinimum() {
        let bounds = CGSize(width: 30, height: 400)
        let rect = CGRect(x: 0, y: 0, width: 30, height: 400)
        XCTAssertEqual(
            ImageCropGeometry.resize(rect, handle: .left, delta: CGPoint(x: 100, y: 0), bounds: bounds), rect)
    }

    func testSourceAndDisplayRectsRoundTripAtAnyScale() {
        let source = CGSize(width: 3000, height: 2000)
        let display = CGSize(width: 300, height: 200)
        let crop = CGRect(x: 300, y: 500, width: 1200, height: 900)
        let shown = ImageCropGeometry.displayRect(crop, source: source, display: display)
        XCTAssertEqual(shown, CGRect(x: 30, y: 50, width: 120, height: 90))
        XCTAssertEqual(ImageCropGeometry.sourceRect(shown, source: source, display: display), crop)
        // A dragged frame snaps to whole source pixels inside the photo.
        let snapped = ImageCropGeometry.sourceRect(
            CGRect(x: 0.04, y: 0.03, width: 299.99, height: 199.96), source: source, display: display)
        XCTAssertEqual(snapped, CGRect(origin: .zero, size: source))
    }
}
