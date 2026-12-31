#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class ComponentAX3Tests: XCTestCase {
    private let theme = ShinTheme.shinphonyDark

    private final class Host: UIViewController {
        let subject: UIView
        init(_ subject: UIView) { self.subject = subject; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidLoad() {
            super.viewDidLoad()
            subject.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subject)
            NSLayoutConstraint.activate([
                subject.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
                subject.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
                subject.topAnchor.constraint(equalTo: view.topAnchor, constant: 60),
            ])
        }
    }

    private final class CreatingHost: UIViewController {
        let make: () -> UIView
        private(set) var subject: UIView?
        init(make: @escaping () -> UIView) { self.make = make; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidLoad() {
            super.viewDidLoad()
            let view = make()
            subject = view
            view.translatesAutoresizingMaskIntoConstraints = false
            self.view.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: self.view.leadingAnchor, constant: 16),
                view.topAnchor.constraint(equalTo: self.view.topAnchor, constant: 60),
            ])
        }
    }

    private func hostCreating(_ category: UIContentSizeCategory, _ make: @escaping () -> UIView) -> UIView {
        let controller = CreatingHost(make: make)
        HostRender.host(controller, size: HostRender.Device.iPhone.size, contentSizeCategory: category)
        return controller.subject ?? UIView()
    }

    private func hostAX3(_ view: UIView) {
        host(view, category: .accessibilityExtraExtraLarge)
    }

    private func host(_ view: UIView, category: UIContentSizeCategory) {
        let controller = Host(view)
        HostRender.host(controller, size: HostRender.Device.iPhone.size, contentSizeCategory: category)
    }

    private func assertTitleFullyVisible(_ button: UIButton, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let label = button.titleLabel else {
            XCTFail("\(name) has no title label", file: file, line: line)
            return
        }
        XCTAssertLessThanOrEqual(label.intrinsicContentSize.height, button.bounds.height + 0.5, "\(name) text height in \(button.bounds.height)", file: file, line: line)
        XCTAssertGreaterThanOrEqual(label.frame.minX, 0, name, file: file, line: line)
        XCTAssertLessThanOrEqual(label.frame.maxX, button.bounds.width + 0.5, name, file: file, line: line)
        XCTAssertGreaterThanOrEqual(label.frame.minY, 0, name, file: file, line: line)
        XCTAssertLessThanOrEqual(label.frame.maxY, button.bounds.height + 0.5, name, file: file, line: line)
    }

    func testAX3PrimaryButtonLabelFullyVisible() {
        let button = ShinPrimaryButton(theme: theme, title: "Continue working", onTap: {})
        hostAX3(button)
        assertTitleFullyVisible(button, "primary")
    }

    func testAX3SecondaryButtonLabelFullyVisible() {
        let button = ShinSecondaryButton(theme: theme, title: "Cancel changes", onTap: {})
        hostAX3(button)
        assertTitleFullyVisible(button, "secondary")
    }

    func testAX3TextActionLabelFullyVisible() {
        let action = ShinTextAction(theme: theme, title: "Save configuration", confirm: true, onTap: {})
        hostAX3(action)
        assertTitleFullyVisible(action, "textAction")
    }

    func testAX3PillSegmentLabelFullyVisible() {
        let segment = ShinPillSegment(theme: theme, label: "Password", isSelected: true, onSelect: { _ in })
        hostAX3(segment)
        let needed = segment.titleLabel.intrinsicContentSize.width + 16
        XCTAssertLessThanOrEqual(needed, segment.bounds.width - 24 + 1)
        XCTAssertLessThanOrEqual(segment.titleLabel.frame.maxX, segment.pillView.bounds.width + 0.5)
        XCTAssertLessThanOrEqual(segment.titleLabel.frame.maxY, segment.pillView.bounds.height + 0.5)
    }
    func testPrimaryButtonTitleCenteredAtDefaultSize() {
        let button = ShinPrimaryButton(theme: theme, title: "Continue", onTap: {})
        host(button, category: .large)
        guard let label = button.titleLabel else { XCTFail("no title label"); return }
        XCTAssertEqual(label.frame.midX, button.bounds.midX, accuracy: 1)
    }

    func testPrimaryButtonTitleCenteredAtAX3() {
        let button = ShinPrimaryButton(theme: theme, title: "Continue", onTap: {})
        hostAX3(button)
        guard let label = button.titleLabel else { XCTFail("no title label"); return }
        XCTAssertEqual(label.frame.midX, button.bounds.midX, accuracy: 1)
    }

    func testSecondaryAndTextActionTitlesCenteredAtAX3() {
        let secondary = ShinSecondaryButton(theme: theme, title: "Cancel", onTap: {})
        hostAX3(secondary)
        XCTAssertEqual(secondary.titleLabel?.frame.midX ?? -1, secondary.bounds.midX, accuracy: 1)
        let action = ShinTextAction(theme: theme, title: "Save", confirm: true, onTap: {})
        hostAX3(action)
        XCTAssertEqual(action.titleLabel?.frame.midX ?? -1, action.bounds.midX, accuracy: 1)
    }

    func testIconsGrowAtAX3() {
        let defaultButton = hostCreating(.large) {
            ShinIconButton(theme: self.theme, systemImage: "plus", label: "New", onTap: {})
        } as? ShinIconButton
        let ax3Button = hostCreating(.accessibilityExtraExtraLarge) {
            ShinIconButton(theme: self.theme, systemImage: "plus", label: "New", onTap: {})
        } as? ShinIconButton
        let defaultIconHeight = defaultButton?.imageView?.bounds.height ?? 0
        let ax3IconHeight = ax3Button?.imageView?.bounds.height ?? 0
        XCTAssertGreaterThan(defaultIconHeight, 0)
        XCTAssertGreaterThan(ax3IconHeight, defaultIconHeight)

        let defaultItem = hostCreating(.large) {
            ShinToolSegmentItem(theme: self.theme, segment: ShinToolSegment(systemImage: "terminal", label: "Terminal"))
        } as? ShinToolSegmentItem
        let ax3Item = hostCreating(.accessibilityExtraExtraLarge) {
            ShinToolSegmentItem(theme: self.theme, segment: ShinToolSegment(systemImage: "terminal", label: "Terminal"))
        } as? ShinToolSegmentItem
        XCTAssertGreaterThan(defaultItem?.imageView.bounds.height ?? 0, 0)
        XCTAssertGreaterThan(ax3Item?.imageView.bounds.height ?? 0, defaultItem?.imageView.bounds.height ?? 0)
    }

    func testCornerRadiiStayAtTokensAtAX3() {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraLarge] {
            let primary = ShinPrimaryButton(theme: theme, title: "Continue", onTap: {})
            host(primary, category: category)
            XCTAssertEqual(primary.configuration?.background.cornerRadius ?? -1, ShinRadius.control, accuracy: 0.001)
            let secondary = ShinSecondaryButton(theme: theme, title: "Cancel", onTap: {})
            host(secondary, category: category)
            XCTAssertEqual(secondary.configuration?.background.cornerRadius ?? -1, ShinRadius.control, accuracy: 0.001)
            let field = ShinTextField(theme: theme, label: "Name")
            host(field, category: category)
            XCTAssertEqual(field.textField.layer.cornerRadius, ShinRadius.control, accuracy: 0.001)
        }
    }

    private final class RenderingHost: UIViewController {
        let make: () -> UIView
        private(set) var subject: UIView?
        init(make: @escaping () -> UIView) { self.make = make; super.init(nibName: nil, bundle: nil) }
        required init?(coder: NSCoder) { fatalError() }
        override func viewDidLoad() {
            super.viewDidLoad()
            let view = make()
            subject = view
            view.translatesAutoresizingMaskIntoConstraints = false
            self.view.addSubview(view)
            NSLayoutConstraint.activate([
                view.leadingAnchor.constraint(equalTo: self.view.leadingAnchor, constant: 16),
                view.trailingAnchor.constraint(equalTo: self.view.trailingAnchor, constant: -16),
                view.topAnchor.constraint(equalTo: self.view.topAnchor, constant: 60),
            ])
        }
    }

    private func measuredCornerRadius(image: UIImage, buttonFrame: CGRect) -> Double? {
        guard let cgImage = image.cgImage, cgImage.width > 0, cgImage.height > 0 else { return nil }
        let scale = Double(cgImage.width) / 393.0
        let width = cgImage.width
        let height = cgImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        return pixels.withUnsafeMutableBufferPointer { buffer -> Double? in
            guard let context = CGContext(
                data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            func closerToAccent(_ xPx: Int, yPx: Int) -> Bool {
                let index = yPx * width * 4 + xPx * 4
                guard index + 2 < buffer.count else { return false }
                let r = Double(buffer[index]); let g = Double(buffer[index + 1]); let b = Double(buffer[index + 2])
                let accent = (theme.accent.red * 255, theme.accent.green * 255, theme.accent.blue * 255)
                let frame = (theme.frame.red * 255, theme.frame.green * 255, theme.frame.blue * 255)
                func dist(_ c: (Double, Double, Double)) -> Double {
                    (r - c.0) * (r - c.0) + (g - c.1) * (g - c.1) + (b - c.2) * (b - c.2)
                }
                return dist(accent) < dist(frame)
            }
            var estimates: [Double] = []
            for dyPt in [3.0, 5.0, 7.0, 9.0] {
                let yPx = Int((Double(buttonFrame.minY) + dyPt) * scale)
                guard yPx >= 0, yPx < height else { continue }
                var xPx = Int(Double(buttonFrame.minX) * scale)
                while xPx < width, !closerToAccent(xPx, yPx: yPx) { xPx += 1 }
                guard xPx < width else { continue }
                let inset = Double(xPx) / scale - Double(buttonFrame.minX)
                if inset <= 0.25 { continue }
                estimates.append(inset + dyPt + (2 * inset * dyPt).squareRoot())
            }
            guard !estimates.isEmpty else { return nil }
            return estimates.sorted()[estimates.count / 2]
        }
    }

    func testDrawnBackgroundRadiusStaysAtTokenAtAX3() throws {
        for category in [UIContentSizeCategory.large, .accessibilityExtraExtraLarge] {
            let controller = RenderingHost {
                ShinPrimaryButton(theme: self.theme, title: "Continue", onTap: {})
            }
            let png = try HostRender.png(
                of: controller, size: HostRender.Device.iPhone.size, contentSizeCategory: category)
            let image = try XCTUnwrap(UIImage(data: png))
            let button = try XCTUnwrap(controller.subject)
            guard let radius = measuredCornerRadius(image: image, buttonFrame: button.frame) else {
                XCTFail("no radius at \(category.rawValue) frame=\(button.frame) imageSize=\(image.size) pngBytes=\(png.count)")
                continue
            }
            XCTAssertEqual(radius, ShinRadius.control, accuracy: 2.5, "drawn radius at \(category.rawValue) frame=\\(button.frame)")
        }
    }

}
#endif
