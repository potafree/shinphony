#if canImport(UIKit)
import HostRender
import ShinDesign
import UIKit
@testable import TerminalScreen

/// A sheet in place for a host render: the page (or a plain backdrop) dimmed
/// behind it, the sheet's navigation controller at the bottom on a phone and
/// centred like a form sheet on a pad, with the system sheet corners.
@MainActor
final class F6SheetScene: UIViewController {
    private let backdrop: UIViewController?
    private let sheet: UIViewController
    private let sheetHeight: (CGFloat) -> CGFloat
    private let dim = UIView()

    /// `height` is the sheet height for a given sheet width.
    init(backdrop: UIViewController? = nil, sheet: UIViewController, height: @escaping (CGFloat) -> CGFloat) {
        self.backdrop = backdrop
        self.sheet = sheet
        sheetHeight = height
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        if let backdrop {
            addChild(backdrop)
            backdrop.view.frame = view.bounds
            backdrop.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(backdrop.view)
            backdrop.didMove(toParent: self)
        }
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.28)
        dim.frame = view.bounds
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(dim)

        // The host does not lay out the navigation bar: reserve its height so the content sits where it will.
        let content = (sheet as? UINavigationController)?.topViewController ?? sheet
        content.additionalSafeAreaInsets.top = 56
        addChild(sheet)
        sheet.view.layer.cornerRadius = ShinRadius.sheet
        sheet.view.layer.cornerCurve = .continuous
        sheet.view.layer.masksToBounds = true
        view.addSubview(sheet.view)
        sheet.didMove(toParent: self)
        sheet.beginAppearanceTransition(true, animated: false)
        sheet.endAppearanceTransition()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let pad = view.bounds.width >= HostRender.compactWidthLimit
        let preferredWidth = sheet.modalPresentationStyle == .formSheet && sheet.preferredContentSize.width > 0
            ? sheet.preferredContentSize.width : 540
        let width = pad ? min(preferredWidth, view.bounds.width - 48) : view.bounds.width
        let height = min(sheetHeight(width) + (pad ? 0 : 34), view.bounds.height - 60)
        if pad {
            sheet.view.layer.maskedCorners = [
                .layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner]
            sheet.view.frame = CGRect(
                x: (view.bounds.width - width) / 2, y: (view.bounds.height - height) / 2, width: width, height: height)
        } else {
            sheet.view.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            sheet.view.frame = CGRect(x: 0, y: view.bounds.height - height, width: width, height: height)
        }
    }
}
#endif
