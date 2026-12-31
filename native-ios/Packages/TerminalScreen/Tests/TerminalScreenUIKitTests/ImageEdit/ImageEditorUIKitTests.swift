#if canImport(UIKit)
import HostRender
import PencilKit
import ShinDesign
import UIKit
import XCTest
@testable import TerminalScreen

/// F6b (#758): the image editor. The crop rect and the markup are in the
/// exported PNG, undo and redo share one history, Cancel returns nothing.
/// Ported intent of `flutter_test/screenshot_edit_test.dart` and
/// `flutter_test/screenshot_editor_layout_test.dart`.
@MainActor
final class ImageEditorUIKitTests: XCTestCase {
    /// 300 x 200 px: red left half, blue right half.
    static func sample(width: Int = 300, height: Int = 200) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor(red: 1, green: 0, blue: 0, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width / 2, height: size.height))
            UIColor(red: 0, green: 0, blue: 1, alpha: 1).setFill()
            context.fill(CGRect(x: size.width / 2, y: 0, width: size.width / 2, height: size.height))
        }
    }

    /// A pale picture for the renders, so the red ink shows (it does not on the red half of `sample`).
    static func paleSample(width: Int = 300, height: Int = 200) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            UIColor(white: 0.93, alpha: 1).setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor(red: 0.16, green: 0.2, blue: 0.3, alpha: 1).setFill()
            context.fill(CGRect(x: 0, y: 0, width: size.width, height: size.height / 5))
        }
    }

    private func pixel(_ data: Data, x: Int, y: Int) throws -> (r: Int, g: Int, b: Int) {
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        var bytes = [UInt8](repeating: 0, count: 4)
        let context = try XCTUnwrap(CGContext(
            data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return (Int(bytes[0]), Int(bytes[1]), Int(bytes[2]))
    }

    /// One flat colour, for the markup pixels to show against.
    static func solid(_ color: UIColor, width: Int = 120, height: Int = 90) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let size = CGSize(width: width, height: height)
        return UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    /// Colours from PencilKit and tokens live in different colour spaces; compare their components.
    private func assertColour(
        _ actual: UIColor?, _ expected: UIColor, label: String = "",
        file: StaticString = #filePath, line: UInt = #line
    ) {
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
        var er: CGFloat = 0, eg: CGFloat = 0, eb: CGFloat = 0, ea: CGFloat = 0
        XCTAssertTrue(actual?.getRed(&ar, green: &ag, blue: &ab, alpha: &aa) ?? false, label, file: file, line: line)
        XCTAssertTrue(expected.getRed(&er, green: &eg, blue: &eb, alpha: &ea), label, file: file, line: line)
        XCTAssertEqual(ar, er, accuracy: 0.02, label, file: file, line: line)
        XCTAssertEqual(ag, eg, accuracy: 0.02, label, file: file, line: line)
        XCTAssertEqual(ab, eb, accuracy: 0.02, label, file: file, line: line)
        XCTAssertEqual(aa, ea, accuracy: 0.02, label, file: file, line: line)
    }

    private func size(_ data: Data) throws -> CGSize {
        let image = try XCTUnwrap(UIImage(data: data)?.cgImage)
        return CGSize(width: image.width, height: image.height)
    }

    private func stroke(from start: CGPoint, to end: CGPoint, width: CGFloat = 12) -> PKStroke {
        ImageEditRenderer.stroke(through: [start, end], width: width)
    }

    private func editor(
        theme: ShinTheme = .appDark, data: Data = ImageEditorUIKitTests.sample(),
        device: HostRender.Device = .iPhone, category: UIContentSizeCategory = .large
    ) -> (ImageEditorViewController, UINavigationController) {
        let editor = ImageEditorViewController(theme: theme, data: data, name: "IMG_0042.heic", hostName: "Mac mini")
        let nav = editor.makePresentation()
        HostRender.host(nav, size: device.size, theme: theme.isDark ? .dark : .light, contentSizeCategory: category)
        nav.beginAppearanceTransition(true, animated: false)
        nav.endAppearanceTransition()
        nav.view.layoutIfNeeded()
        return (editor, nav)
    }

    // MARK: - Renderer

    func testTheCropRectIsAppliedToTheExport() throws {
        let image = try ImageEditRenderer.decode(Self.sample())
        XCTAssertEqual(image.pixelSize, CGSize(width: 300, height: 200))
        let crop = CGRect(x: 120, y: 50, width: 100, height: 80)
        let data = try ImageEditRenderer.export(image, crop: crop, drawing: PKDrawing())
        XCTAssertEqual(try size(data), CGSize(width: 100, height: 80))
        // Source x 120...149 is red, 150...219 is blue.
        let left = try pixel(data, x: 5, y: 40)
        let right = try pixel(data, x: 60, y: 40)
        XCTAssertGreaterThan(left.r, 200); XCTAssertLessThan(left.b, 60)
        XCTAssertGreaterThan(right.b, 200); XCTAssertLessThan(right.r, 60)
    }

    func testMarkupChangesTheExportedBytesWhereItWasDrawn() throws {
        let image = try ImageEditRenderer.decode(Self.sample())
        let full = CGRect(x: 0, y: 0, width: 300, height: 200)
        let plain = try ImageEditRenderer.export(image, crop: full, drawing: PKDrawing())
        // A stroke across the blue half, in source pixels.
        let drawing = PKDrawing(strokes: [stroke(from: CGPoint(x: 170, y: 100), to: CGPoint(x: 280, y: 100))])
        let marked = try ImageEditRenderer.export(image, crop: full, drawing: drawing)
        XCTAssertNotEqual(marked, plain)
        XCTAssertEqual(try size(marked), CGSize(width: 300, height: 200))
        let onStroke = try pixel(marked, x: 225, y: 100)
        XCTAssertGreaterThan(onStroke.r, 180, "the markup is red on the blue half: \(onStroke)")
        XCTAssertLessThan(onStroke.b, 120)
        let away = try pixel(marked, x: 225, y: 30)
        XCTAssertGreaterThan(away.b, 200, "pixels away from the stroke are untouched: \(away)")
        // Cropped: the stroke stays on the same source pixels.
        let cropped = try ImageEditRenderer.export(
            image, crop: CGRect(x: 150, y: 50, width: 150, height: 100), drawing: drawing)
        let shifted = try pixel(cropped, x: 75, y: 50)
        XCTAssertGreaterThan(shifted.r, 180, "\(shifted)")
    }

    func testInvalidBytesOversizedImagesAndBadCropsFailBeforeUpload() throws {
        XCTAssertThrowsError(try ImageEditRenderer.decode(Data("not an image".utf8)))
        XCTAssertThrowsError(try ImageEditRenderer.decode(Data()))
        XCTAssertThrowsError(try ImageEditRenderer.decode(Self.sample(width: 4000, height: 2100))) { error in
            XCTAssertEqual(error as? ImageEditError, .tooManyPixels)
        }
        let image = try ImageEditRenderer.decode(Self.sample())
        for crop in [CGRect(x: 250, y: 0, width: 100, height: 100), CGRect(x: 0, y: 0, width: 0, height: 10),
                     CGRect(x: -1, y: 0, width: 10, height: 10)] {
            XCTAssertThrowsError(try ImageEditRenderer.export(image, crop: crop, drawing: PKDrawing()), "\(crop)") {
                XCTAssertEqual($0 as? ImageEditError, .invalidCrop)
            }
        }
    }

    // MARK: - Editor

    func testTheEditorHasCancelAndDoneAndStartsInCropWithTheWholeImage() throws {
        let (editor, nav) = editor()
        XCTAssertEqual(nav.modalPresentationStyle, .fullScreen)
        XCTAssertEqual(editor.title, "Edit Image")
        XCTAssertEqual(editor.navigationItem.leftBarButtonItem?.accessibilityIdentifier, "image-editor.cancel")
        XCTAssertEqual(editor.navigationItem.rightBarButtonItem?.accessibilityIdentifier, "image-editor.done")
        XCTAssertEqual(editor.tool, .crop)
        XCTAssertEqual(editor.toolControl.numberOfSegments, 5)
        XCTAssertEqual(
            (0 ..< 5).map { editor.toolControl.titleForSegment(at: $0) },
            ["Crop", "Draw", "Cover", "Arrow", "Box"])
        XCTAssertEqual(editor.state.crop, CGRect(x: 0, y: 0, width: 300, height: 200))
        XCTAssertEqual(editor.hintLabel.text, "Drag the frame edges to crop")
        XCTAssertFalse(editor.undoButton.isEnabled)
        XCTAssertFalse(editor.redoButton.isEnabled)
        XCTAssertFalse(editor.resetButton.isEnabled)
        XCTAssertFalse(editor.canvasView.isUserInteractionEnabled, "crop mode does not draw")
        // The image is shown whole, with its aspect ratio, inside the page.
        let frame = editor.imageView.frame
        XCTAssertEqual(frame.width / frame.height, 1.5, accuracy: 0.01)
        XCTAssertGreaterThan(frame.width, 200)
        XCTAssertTrue(editor.view.bounds.contains(editor.imageView.convert(editor.imageView.bounds, to: editor.view)))
    }

    func testDoneExportsTheCropAndTheMarkup() throws {
        let original = Self.sample()
        let (editor, _) = editor(data: original)
        var results: [AttachmentInputBox] = []
        editor.onFinish = { results.append(AttachmentInputBox($0)) }
        editor.applyCrop(CGRect(x: 150, y: 0, width: 150, height: 200))
        editor.selectTool(.draw)
        XCTAssertTrue(editor.canvasView.isUserInteractionEnabled)
        XCTAssertEqual(editor.hintLabel.text, "Draw directly on the image")
        editor.addStroke(stroke(from: CGPoint(x: 170, y: 100), to: CGPoint(x: 280, y: 100)))
        editor.done()
        XCTAssertEqual(results.count, 1)
        let output = try XCTUnwrap(results.first?.input)
        let data = try XCTUnwrap(output.data)
        XCTAssertNotEqual(data, original)
        XCTAssertEqual(output.name, "IMG_0042-edited.png")
        XCTAssertEqual(output.mimeType, "image/png")
        XCTAssertEqual(try size(data), CGSize(width: 150, height: 200))
        let onStroke = try pixel(data, x: 75, y: 100)
        XCTAssertGreaterThan(onStroke.r, 180, "\(onStroke)")
    }

    func testCancelReturnsNothing() throws {
        let (editor, _) = editor()
        var results: [AttachmentInputBox] = []
        editor.onFinish = { results.append(AttachmentInputBox($0)) }
        editor.applyCrop(CGRect(x: 0, y: 0, width: 100, height: 100))
        editor.cancel()
        XCTAssertEqual(results.count, 1)
        XCTAssertNil(results.first?.input)
    }

    func testCropAndMarkupShareOneUndoHistory() throws {
        let (editor, _) = editor()
        let whole = CGRect(x: 0, y: 0, width: 300, height: 200)
        let crop = CGRect(x: 30, y: 20, width: 200, height: 150)
        editor.applyCrop(crop)
        editor.selectTool(.draw)
        editor.addStroke(stroke(from: CGPoint(x: 60, y: 60), to: CGPoint(x: 120, y: 120)))
        XCTAssertEqual(editor.state.crop, crop)
        XCTAssertEqual(editor.state.drawing.strokes.count, 1)
        XCTAssertTrue(editor.undoButton.isEnabled)
        XCTAssertTrue(editor.resetButton.isEnabled)

        editor.undo()
        XCTAssertEqual(editor.state.drawing.strokes.count, 0)
        XCTAssertEqual(editor.state.crop, crop)
        XCTAssertEqual(editor.canvasView.drawing.strokes.count, 0, "the canvas follows the history")
        editor.undo()
        XCTAssertEqual(editor.state.crop, whole)
        XCTAssertFalse(editor.undoButton.isEnabled)
        XCTAssertTrue(editor.redoButton.isEnabled)

        editor.redo()
        editor.redo()
        XCTAssertEqual(editor.state.crop, crop)
        XCTAssertEqual(editor.state.drawing.strokes.count, 1)
        XCTAssertFalse(editor.redoButton.isEnabled)

        editor.reset()
        XCTAssertEqual(editor.state.crop, whole)
        XCTAssertEqual(editor.state.drawing.strokes.count, 0)
        editor.undo()
        XCTAssertEqual(editor.state.crop, crop, "Reset is one undoable step")
        XCTAssertEqual(editor.state.drawing.strokes.count, 1)
    }

    func testTheCropFrameFollowsTheStateOnScreen() throws {
        let (editor, _) = editor()
        editor.applyCrop(CGRect(x: 150, y: 0, width: 150, height: 200))
        editor.view.layoutIfNeeded()
        let image = editor.imageView.frame
        let frame = editor.cropOverlay.cropFrame
        XCTAssertEqual(frame.minX, image.width / 2, accuracy: 1)
        XCTAssertEqual(frame.width, image.width / 2, accuracy: 1)
        XCTAssertEqual(frame.height, image.height, accuracy: 1)
    }

    func testAnUnreadableImageExplainsAndDisablesDone() throws {
        let (editor, _) = editor(data: Data("nope".utf8))
        XCTAssertFalse(editor.errorLabel.isHidden)
        XCTAssertTrue(editor.errorLabel.text?.hasPrefix("Cannot edit this image.") ?? false)
        XCTAssertEqual(editor.navigationItem.rightBarButtonItem?.isEnabled, false)
        XCTAssertFalse(editor.toolControl.isEnabled)
    }

    func testControlsAreFortyFourPointTargetsAtDefaultAndAccessibilitySizes() throws {
        for (device, category) in [(HostRender.Device.iPhone, UIContentSizeCategory.large),
                                   (.iPhone, .accessibilityExtraLarge), (.iPad, .accessibilityExtraLarge)] {
            let (editor, _) = editor(device: device, category: category)
            for control in [editor.undoButton, editor.redoButton, editor.resetButton] as [UIView] {
                XCTAssertGreaterThanOrEqual(control.bounds.height, 44, "\(type(of: control)) \(category.rawValue)")
                XCTAssertGreaterThanOrEqual(control.bounds.width, 44)
                let inPage = control.convert(control.bounds, to: editor.view)
                XCTAssertTrue(editor.view.bounds.insetBy(dx: -0.5, dy: -0.5).contains(inPage),
                              "\(type(of: control)) is on screen at \(category.rawValue): \(inPage)")
            }
            // Five tools grow wider than the bar at accessibility sizes and scroll inside this host.
            let toolHost = try XCTUnwrap(editor.toolControl.superview)
            XCTAssertGreaterThanOrEqual(editor.toolControl.bounds.height, 44)
            let toolHostFrame = toolHost.convert(toolHost.bounds, to: editor.view)
            XCTAssertTrue(editor.view.bounds.insetBy(dx: -0.5, dy: -0.5).contains(toolHostFrame),
                          "the tool switch row is on screen at \(category.rawValue): \(toolHostFrame)")
            XCTAssertGreaterThan(editor.imageView.frame.height, 80, "the image keeps room at \(category.rawValue)")
            for button in [editor.undoButton, editor.redoButton, editor.resetButton] {
                XCTAssertFalse((button.accessibilityLabel ?? "").isEmpty)
            }
        }
    }

    // MARK: round 2 (review-round-01)

    /// One row at the default size. At accessibility sizes the tool switch has its own full-width row with the
    /// three actions under it, and the action glyphs stay inside their 44 pt targets (round 1: the segment was
    /// squeezed to a third of the bar and the glyphs were larger than the buttons).
    func testControlsStackAtAccessibilitySizesAndGlyphsStayModerate() throws {
        let (regular, _) = editor()
        regular.selectTool(.draw)
        regular.view.layoutIfNeeded()
        let regularTool = regular.toolControl.convert(regular.toolControl.bounds, to: regular.view)
        let regularActions = regular.undoButton.convert(regular.undoButton.bounds, to: regular.view)
        XCTAssertGreaterThanOrEqual(
            regularActions.minY, regularTool.maxY - 0.5, "the tool switch keeps its own row")
        XCTAssertFalse(regular.controlsAreStacked)

        for device in [HostRender.Device.iPhone, .iPad] {
            let (large, _) = editor(device: device, category: .accessibilityExtraExtraExtraLarge)
            large.selectTool(.draw)
            large.view.layoutIfNeeded()
            XCTAssertTrue(large.controlsAreStacked)
            let host = try XCTUnwrap(large.toolControl.superview)
            let hostFrame = host.convert(host.bounds, to: large.view)
            let hint = large.hintLabel.convert(large.hintLabel.bounds, to: large.view)
            XCTAssertEqual(hostFrame.width, hint.width, accuracy: 1, "the tool switch takes the bar width")
            let tool = large.toolControl.convert(large.toolControl.bounds, to: large.view)
            XCTAssertGreaterThanOrEqual(
                tool.width + 4, large.toolControl.naturalWidth(), "no title is lost")
            for button in [large.undoButton, large.redoButton] {
                let frame = button.convert(button.bounds, to: large.view)
                XCTAssertGreaterThanOrEqual(frame.minY, hostFrame.maxY, "actions sit under the tool switch")
                XCTAssertGreaterThanOrEqual(frame.height, 44)
                let glyph = try XCTUnwrap(button.imageView).bounds.size
                XCTAssertLessThanOrEqual(max(glyph.width, glyph.height), 44, "\(button.accessibilityLabel ?? "") glyph \(glyph)")
            }
            // #776: Reset is a text label, not the rotate glyph, and still a 44 pt target.
            let reset = large.resetButton.convert(large.resetButton.bounds, to: large.view)
            XCTAssertGreaterThanOrEqual(reset.minY, hostFrame.maxY)
            XCTAssertGreaterThanOrEqual(reset.height, 44)
            XCTAssertGreaterThanOrEqual(reset.width, 44)
            XCTAssertNil(large.resetButton.imageView?.image)
            XCTAssertGreaterThan(large.imageView.frame.height, 80, "the image keeps room")
        }
    }

    // MARK: - Cover, Arrow and Box (#773)

    /// #773: the cover must replace the pixels under it in the exported PNG, not paint translucent ink over them.
    func testTheCoverReplacesTheSourcePixelsInTheExport() throws {
        let magenta = try ImageEditRenderer.decode(
            Self.solid(UIColor(red: 1, green: 0, blue: 1, alpha: 1), width: 120, height: 90))
        let full = CGRect(x: 0, y: 0, width: 120, height: 90)
        let cover = CGRect(x: 30, y: 20, width: 50, height: 40)
        let data = try ImageEditRenderer.export(
            magenta, crop: full, drawing: PKDrawing(), covers: [cover])
        // Every interior pixel is the opaque cover colour; no source pixel survives inside it.
        for x in stride(from: 35, through: 75, by: 5) {
            for y in stride(from: 25, through: 55, by: 5) {
                let pixel = try pixel(data, x: x, y: y)
                XCTAssertEqual(pixel.r, 0, "source shows through at \(x),\(y): \(pixel)")
                XCTAssertEqual(pixel.g, 0, "source shows through at \(x),\(y): \(pixel)")
                XCTAssertEqual(pixel.b, 0, "source shows through at \(x),\(y): \(pixel)")
            }
        }
        // Outside the cover the image is untouched.
        let outside = try pixel(data, x: 100, y: 80)
        XCTAssertGreaterThan(outside.r, 200)
        XCTAssertGreaterThan(outside.b, 200)
        XCTAssertLessThan(outside.g, 60)
    }

    /// #773 round 2: a Cover drawn after a freehand stroke hides the stroke's pixels too, not just the source.
    func testTheCoverHidesAFreehandStrokeUnderIt() throws {
        let white = try ImageEditRenderer.decode(Self.solid(.white, width: 120, height: 90))
        let full = CGRect(x: 0, y: 0, width: 120, height: 90)
        // A red stroke straight through the cover region.
        let drawing = PKDrawing(strokes: [
            stroke(from: CGPoint(x: 10, y: 45), to: CGPoint(x: 110, y: 45), width: 8)
        ])
        let cover = CGRect(x: 40, y: 30, width: 40, height: 30)
        let data = try ImageEditRenderer.export(
            white, crop: full, drawing: drawing, covers: [cover])
        // Inside the cover every pixel is pure cover colour, even where the stroke passed.
        for x in stride(from: 44, through: 76, by: 4) {
            for y in stride(from: 34, through: 56, by: 4) {
                let pixel = try pixel(data, x: x, y: y)
                XCTAssertEqual(pixel.r, 0, "the stroke shows through the cover at \(x),\(y): \(pixel)")
                XCTAssertEqual(pixel.g, 0, "the stroke shows through the cover at \(x),\(y): \(pixel)")
                XCTAssertEqual(pixel.b, 0, "the stroke shows through the cover at \(x),\(y): \(pixel)")
            }
        }
        // The stroke is still red outside the cover.
        let onStroke = try pixel(data, x: 20, y: 45)
        XCTAssertGreaterThan(onStroke.r, 150, "the stroke is outside the cover: \(onStroke)")
        XCTAssertLessThan(onStroke.g, 120)
    }

    /// #773: the arrow and the rectangle outline are in the exported PNG, and in source pixels like the drawing.
    func testTheArrowAndBoxMarkupAreBothExported() throws {
        let white = try ImageEditRenderer.decode(Self.solid(.white, width: 200, height: 140))
        let full = CGRect(x: 0, y: 0, width: 200, height: 140)
        let arrow = ImageEditArrow(
            start: CGPoint(x: 20, y: 20), end: CGPoint(x: 160, y: 100), ink: .red, width: 6)
        let box = ImageEditBox(rect: CGRect(x: 40, y: 40, width: 80, height: 60), ink: .red, width: 4)
        let data = try ImageEditRenderer.export(
            white, crop: full, drawing: PKDrawing(), arrows: [arrow], boxes: [box])
        let shaft = try pixel(data, x: 90, y: 60)
        XCTAssertGreaterThan(shaft.r, 150, "the arrow shaft is drawn: \(shaft)")
        XCTAssertLessThan(shaft.g, 120)
        let edge = try pixel(data, x: 110, y: 40)
        XCTAssertGreaterThan(edge.r, 150, "the box edge is drawn: \(edge)")
        XCTAssertLessThan(edge.g, 120)
        let away = try pixel(data, x: 90, y: 80)
        XCTAssertGreaterThan(away.r, 200, "inside the box is untouched: \(away)")
        XCTAssertGreaterThan(away.g, 200)
    }

    /// #773: Cover, Arrow and Box are steps in the same single undo history as Crop and Draw.
    func testCoverArrowAndBoxShareOneUndoHistory() throws {
        let (editor, _) = editor()
        let cover = CGRect(x: 10, y: 10, width: 40, height: 30)
        let arrow = ImageEditArrow(
            start: CGPoint(x: 60, y: 60), end: CGPoint(x: 120, y: 60), ink: .red, width: 6)
        let box = ImageEditBox(rect: CGRect(x: 150, y: 100, width: 60, height: 40), ink: .red, width: 4)
        editor.addCover(cover)
        editor.addArrow(arrow)
        editor.addBox(box)
        XCTAssertEqual(editor.state.covers, [cover])
        XCTAssertEqual(editor.state.arrows, [arrow])
        XCTAssertEqual(editor.state.boxes, [box])
        XCTAssertTrue(editor.resetButton.isEnabled)

        editor.undo()
        editor.undo()
        editor.undo()
        XCTAssertTrue(editor.state.covers.isEmpty)
        XCTAssertTrue(editor.state.arrows.isEmpty)
        XCTAssertTrue(editor.state.boxes.isEmpty)
        XCTAssertEqual(editor.state.crop, CGRect(x: 0, y: 0, width: 300, height: 200))
        XCTAssertFalse(editor.undoButton.isEnabled)
        XCTAssertTrue(editor.redoButton.isEnabled)

        editor.redo()
        editor.redo()
        editor.redo()
        XCTAssertEqual(editor.state.covers, [cover])
        XCTAssertEqual(editor.state.arrows, [arrow])
        XCTAssertEqual(editor.state.boxes, [box])
        XCTAssertFalse(editor.redoButton.isEnabled)

        editor.reset()
        XCTAssertTrue(editor.state.covers.isEmpty)
        XCTAssertTrue(editor.state.arrows.isEmpty)
        XCTAssertTrue(editor.state.boxes.isEmpty)
    }

    /// #773: committed markup is drawn over the image, exactly where it will be exported.
    func testTheCoverArrowAndBoxAreDrawnOnScreenOverTheImage() throws {
        let (editor, _) = editor()
        editor.addCover(CGRect(x: 10, y: 10, width: 40, height: 30))
        editor.addBox(ImageEditBox(rect: CGRect(x: 150, y: 100, width: 60, height: 40), ink: .red, width: 4))
        editor.addArrow(ImageEditArrow(
            start: CGPoint(x: 60, y: 60), end: CGPoint(x: 220, y: 60), ink: .red, width: 6))
        editor.view.layoutIfNeeded()
        XCTAssertEqual(editor.shapeOverlay.frame, editor.imageView.frame)
        XCTAssertEqual(editor.shapeOverlay.covers.count, 1)
        XCTAssertEqual(editor.shapeOverlay.boxes.count, 1)
        XCTAssertEqual(editor.shapeOverlay.arrows.count, 1)
        XCTAssertFalse(editor.shapeOverlay.covers[0].isEmpty)
    }

    /// #776: the pen has colour and width choices, and they reach the PencilKit tool.
    func testTheDrawPenOffersInkColoursAndStrokeWidths() throws {
        let (editor, _) = editor()
        editor.selectTool(.draw)
        XCTAssertTrue(editor.canvasView.isUserInteractionEnabled)
        XCTAssertFalse(editor.inkPicker.isHidden)
        XCTAssertEqual(editor.inkPicker.colorButtons.count, 4)
        XCTAssertEqual(editor.selectedInk, .red)
        XCTAssertEqual(editor.selectedWidth, .medium)
        for ink in ImageEditInk.allCases {
            editor.selectInk(ink)
            XCTAssertEqual(editor.selectedInk, ink)
            assertColour((editor.canvasView.tool as? PKInkingTool)?.color, ink.color, label: "\(ink)")
        }
        for width in ImageEditLineWidth.allCases {
            editor.selectWidth(width)
            XCTAssertEqual(editor.selectedWidth, width)
            XCTAssertEqual((editor.canvasView.tool as? PKInkingTool)?.width, width.points)
        }
        // Crop has no pen; the markup tools do.
        editor.selectTool(.crop)
        XCTAssertTrue(editor.inkPicker.isHidden)
        editor.selectTool(.arrow)
        XCTAssertFalse(editor.inkPicker.isHidden)
        editor.selectTool(.box)
        XCTAssertFalse(editor.inkPicker.isHidden)
    }

    /// #776: Reset is a text label, not the rotate glyph, and keeps a 44 pt target.
    func testResetIsATextLabelWithAFortyFourPointTarget() throws {
        let (base, _) = editor()
        XCTAssertEqual(base.resetButton.accessibilityLabel, "Reset")
        XCTAssertNil(base.resetButton.imageView?.image, "Reset has no rotate glyph")
        for (device, category) in [(HostRender.Device.iPhone, UIContentSizeCategory.large),
                                   (.iPhone, .accessibilityExtraExtraExtraLarge),
                                   (.iPad, .accessibilityExtraExtraExtraLarge)] {
            let (sized, _) = editor(device: device, category: category)
            XCTAssertGreaterThanOrEqual(sized.resetButton.bounds.height, 44, "\(category.rawValue)")
            XCTAssertGreaterThanOrEqual(sized.resetButton.bounds.width, 44)
            let frame = sized.resetButton.convert(sized.resetButton.bounds, to: sized.view)
            XCTAssertTrue(sized.view.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame))
        }
    }

    /// #773: five tools fit the switch without a title being lost, and every row stays on screen.
    func testTheToolSwitchCarriesFiveToolsAndKeepsItsOwnRow() throws {
        for (device, category) in [(HostRender.Device.iPhone, UIContentSizeCategory.large),
                                   (.iPhone, .accessibilityExtraExtraExtraLarge),
                                   (.iPad, .accessibilityExtraExtraExtraLarge)] {
            let (editor, nav) = editor(device: device, category: category)
            editor.selectTool(.draw)
            // The bar's height comes from the visible rows, so let the layout settle before measuring.
            for _ in 0 ..< 3 { nav.view.setNeedsLayout(); nav.view.layoutIfNeeded() }
            XCTAssertEqual(editor.toolControl.numberOfSegments, 5)
            XCTAssertEqual(
                (0 ..< 5).map { editor.toolControl.titleForSegment(at: $0) },
                ["Crop", "Draw", "Cover", "Arrow", "Box"])
            XCTAssertGreaterThanOrEqual(
                editor.toolControl.bounds.width + 4, editor.toolControl.naturalWidth(),
                "no title is lost at \(device.name)/\(category.rawValue)")
            let host = try XCTUnwrap(editor.toolControl.superview)
            let hostFrame = host.convert(host.bounds, to: editor.view)
            XCTAssertTrue(
                editor.view.bounds.insetBy(dx: -0.5, dy: -0.5).contains(hostFrame),
                "the tool switch row is on screen")
            let ink = editor.inkPicker.convert(editor.inkPicker.bounds, to: editor.view)
            let actionRow = editor.undoButton.convert(editor.undoButton.bounds, to: editor.view)
            let frames = "tool=\(hostFrame) ink=\(ink) actions=\(actionRow)"
            XCTAssertGreaterThanOrEqual(
                ink.minY, hostFrame.maxY - 0.5, "the ink controls sit under the tool switch: \(frames)")
            XCTAssertGreaterThanOrEqual(
                actionRow.minY, ink.maxY - 0.5, "the actions sit under the ink controls: \(frames)")
            XCTAssertGreaterThan(editor.imageView.frame.height, 80, "the image keeps room")
        }
    }

    func testHostRendersTheEditorOnPhoneAndPadInBothThemesAndSizes() throws {
        var written: Set<String> = []
        for device in [HostRender.Device.iPhone, .iPad] {
            for theme in [ShinTheme.appLight, .appDark] {
                for (sizeName, category) in [("default", UIContentSizeCategory.large),
                                             ("ax3", .accessibilityExtraExtraExtraLarge)] {
                    for tool in ImageEditTool.allCases {
                        let (editor, nav) = editor(
                            theme: theme, data: Self.paleSample(), device: device, category: category)
                        editor.applyCrop(CGRect(x: 40, y: 30, width: 220, height: 140))
                        editor.addStroke(stroke(from: CGPoint(x: 70, y: 60), to: CGPoint(x: 230, y: 140), width: 6))
                        editor.addStroke(stroke(from: CGPoint(x: 70, y: 140), to: CGPoint(x: 230, y: 60), width: 6))
                        // Every shape scene carries an example, so its render shows the markup.
                        if tool.dragsShape {
                            editor.addCover(CGRect(x: 55, y: 45, width: 60, height: 24))
                            editor.addBox(ImageEditBox(
                                rect: CGRect(x: 130, y: 95, width: 95, height: 60), ink: .red, width: 4))
                            editor.addArrow(ImageEditArrow(
                                start: CGPoint(x: 45, y: 135), end: CGPoint(x: 150, y: 80), ink: .red, width: 5))
                        }
                        editor.selectTool(tool)
                        nav.view.layoutIfNeeded()
                        // The host cannot draw a PKCanvasView (its strokes are rendered out of process), so the
                        // render shows PencilKit's own image of the canvas drawing, placed on the canvas.
                        let canvas = editor.canvasView
                        let ink = UIImageView(image: canvas.drawing.image(from: canvas.bounds, scale: 2))
                        ink.frame = canvas.frame
                        canvas.superview?.insertSubview(ink, aboveSubview: canvas)
                        let host: HostRender.Theme = theme.isDark ? .dark : .light
                        let data = try HostRender.png(
                            of: nav, size: device.size, theme: host, contentSizeCategory: category)
                        XCTAssertGreaterThan(data.count, 5000)
                        let scene: String
                        switch tool {
                        case .crop: scene = "image-editor"
                        case .draw: scene = "image-editor-draw"
                        case .cover: scene = "image-editor-cover"
                        case .arrow: scene = "image-editor-arrow"
                        case .box: scene = "image-editor-box"
                        }
                        let name = "f6b-\(scene)-\(device.name)-\(host.rawValue)-\(sizeName)"
                        if let directory = HostRender.outputDirectory {
                            try HostRender.write(data, name: name, to: directory)
                        }
                        written.insert(name)
                    }
                }
            }
        }
        XCTAssertEqual(written.count, 40)
    }
}

import ShinFiles

/// `AttachmentInput` is not a class: box it so a closure can record nil too.
struct AttachmentInputBox {
    let input: AttachmentInput?
    init(_ input: AttachmentInput?) { self.input = input }
}
#endif
