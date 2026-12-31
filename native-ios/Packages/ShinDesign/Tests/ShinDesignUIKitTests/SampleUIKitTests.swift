#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
import XCTest

@MainActor
final class SampleUIKitTests: XCTestCase {
    private final class SelectableButton: UIButton {
        override var accessibilityTraits: UIAccessibilityTraits {
            get { isSelected ? super.accessibilityTraits.union([.button, .selected]) : super.accessibilityTraits.union(.button) }
            set { super.accessibilityTraits = newValue }
        }
    }

    private final class SampleViewController: UIViewController {
        let favorite = SelectableButton(type: .system)

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .systemBackground
            favorite.setImage(UIImage(systemName: "star.fill"), for: .normal)
            favorite.accessibilityLabel = "Favorite"
            favorite.isSelected = true
            favorite.accessibilityIdentifier = "sample.favorite"
            favorite.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(favorite)
            NSLayoutConstraint.activate([
                favorite.widthAnchor.constraint(equalToConstant: 44),
                favorite.heightAnchor.constraint(equalToConstant: 44),
                favorite.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
                favorite.topAnchor.constraint(equalTo: view.topAnchor, constant: 60),
            ])
        }
    }

    func testFavoriteHitTargetIsAtLeast44Points() throws {
        let controller = SampleViewController()
        HostRender.host(controller, size: HostRender.Device.iPhone.size)
        let frame = try XCTUnwrap(HostRender.geometry(of: controller.view)["sample.favorite"]).frame
        XCTAssertGreaterThanOrEqual(frame.width, 44)
        XCTAssertGreaterThanOrEqual(frame.height, 44)
        let center = CGPoint(x: frame.midX, y: frame.midY)
        XCTAssertTrue(controller.view.hitTest(center, with: nil) === controller.favorite)
    }

    func testFavoriteHasLabelAndSelectedTrait() {
        let controller = SampleViewController()
        HostRender.host(controller, size: HostRender.Device.iPhone.size)
        XCTAssertEqual(controller.favorite.accessibilityLabel, "Favorite")
        XCTAssertTrue(controller.favorite.accessibilityTraits.contains(.selected))
        XCTAssertTrue(controller.favorite.accessibilityTraits.contains(.button))
        controller.favorite.isSelected = false
        XCTAssertFalse(controller.favorite.accessibilityTraits.contains(.selected))
    }

    func testRendersIPhoneDarkAndIPadLightAtAX3() throws {
        let renders: [(HostRender.Device, HostRender.Theme, UIContentSizeCategory)] = [
            (.iPhone, .dark, .large), (.iPad, .light, .accessibilityExtraLarge),
        ]
        for (device, theme, category) in renders {
            let data = try HostRender.png(of: SampleViewController(), size: device.size, theme: theme, contentSizeCategory: category)
            XCTAssertGreaterThan(data.count, 1000)
            if let directory = HostRender.outputDirectory {
                try HostRender.write(data, name: "ShinDesign-sample-\(device.name)-\(theme.rawValue)-\(category.rawValue)", to: directory)
            }
        }
    }
}
#endif
