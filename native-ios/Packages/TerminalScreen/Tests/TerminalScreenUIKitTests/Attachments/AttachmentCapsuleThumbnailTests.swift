#if canImport(UIKit)
import HostRender
import ShinDesign
import ShinFiles
import UIKit
import XCTest
@testable import TerminalScreen

/// TF237 PR-B (Demand A2a): the direct-upload capsule carries a local
/// thumbnail when the picked file has one, without changing its width cap or
/// its 44pt cancel target; a state without bytes stays backward compatible.
@MainActor
final class AttachmentCapsuleThumbnailTests: XCTestCase {
    private func solidImage(color: UIColor, size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    func testCapsuleDisplaysLocalThumbnailWhenProvidedAndKeepsWidthAndCancelTarget() {
        let capsule = AttachmentUploadCapsuleView(theme: .shinphonyDark)

        // Backward compatible: no bytes, no thumbnail.
        capsule.apply(.init(
            stage: .done, primary: "Uploaded", detail: nil,
            detailIsName: false, progress: 1))
        XCTAssertTrue(capsule.thumbnailImageView.isHidden)

        let data = solidImage(color: .systemBlue, size: CGSize(width: 40, height: 40)).pngData()!
        capsule.apply(.init(
            stage: .uploading, primary: "Uploading 1 of 1", detail: "shot.png",
            detailIsName: true, progress: 0.4, thumbnailData: data))
        XCTAssertFalse(capsule.thumbnailImageView.isHidden)
        XCTAssertNotNil(capsule.thumbnailImageView.image)

        let container = UIViewController()
        container.view.backgroundColor = .black
        container.view.addSubview(capsule)
        NSLayoutConstraint.activate([
            capsule.centerXAnchor.constraint(equalTo: container.view.centerXAnchor),
            capsule.centerYAnchor.constraint(equalTo: container.view.centerYAnchor)
        ])
        HostRender.host(container, size: CGSize(width: 400, height: 200), theme: .dark)
        PageFixtures.settle(container.view)
        XCTAssertLessThanOrEqual(capsule.bounds.width, AttachmentUploadCapsuleView.maxWidth + 0.5)
        XCTAssertEqual(capsule.thumbnailImageView.bounds.width, 28)
        XCTAssertEqual(capsule.thumbnailImageView.bounds.height, 28)
        XCTAssertGreaterThanOrEqual(capsule.cancelButton.bounds.width, ShinHitSize.touch)
        XCTAssertGreaterThanOrEqual(capsule.cancelButton.bounds.height, ShinHitSize.touch)
    }
}
#endif
