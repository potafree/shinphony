#if canImport(UIKit)
import UIKit

/// Geometry and VoiceOver invariants measured on a hosted UIKit controller (NR-78).
/// The audit is intentionally deterministic: it walks the laid-out view tree, never
/// depends on a window, and checks only visible views.
public struct AccessibilityAuditReport: Sendable {
    public let screen: String
    public let width: CGFloat
    public let category: String
    public var truncations: [String] = []
    public var hitTargetViolations: [String] = []
    public var horizontalOverflows: [String] = []
    public var overlaps: [String] = []
    public var voiceOverViolations: [String] = []

    public var totalViolations: Int {
        truncations.count + hitTargetViolations.count + horizontalOverflows.count
            + overlaps.count + voiceOverViolations.count
    }

    public var isClean: Bool { totalViolations == 0 }

    public var summary: String {
        "AXAUDIT \(screen) w=\(Int(width.rounded())) cat=\(category) "
            + "truncations=\(truncations.count) hitTargetViolations=\(hitTargetViolations.count) "
            + "horizontalOverflows=\(horizontalOverflows.count) overlaps=\(overlaps.count) "
            + "voiceOverViolations=\(voiceOverViolations.count)"
    }

    public func detail() -> String {
        var lines = [summary]
        for (label, items) in [
            ("truncation", truncations), ("hitTarget", hitTargetViolations),
            ("horizontalOverflow", horizontalOverflows), ("overlap", overlaps),
            ("voiceOver", voiceOverViolations)
        ] where !items.isEmpty {
            lines.append("  \(label):")
            lines.append(contentsOf: items.map { "    - \($0)" })
        }
        return lines.joined(separator: "\n")
    }
}

public enum AccessibilityAudit {
    /// Hosts `controller` at `size` with `category` and audits every visible subview.
    @MainActor
    @discardableResult
    public static func run(
        _ controller: UIViewController,
        screen: String,
        size: CGSize,
        theme: HostRender.Theme = .dark,
        category: UIContentSizeCategory
    ) -> AccessibilityAuditReport {
        HostRender.host(controller, size: size, theme: theme, contentSizeCategory: category)
        if let navigation = controller as? UINavigationController {
            navigation.beginAppearanceTransition(true, animated: false)
            navigation.endAppearanceTransition()
        } else if let navigation = controller.navigationController {
            navigation.beginAppearanceTransition(true, animated: false)
            navigation.endAppearanceTransition()
        }
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        // UIButton.Configuration titles lazily refresh their labels.
        for button in allViews(controller.view).compactMap({ $0 as? UIButton }) {
            button.updateConfiguration()
            button.titleLabel?.layoutIfNeeded()
        }
        controller.view.layoutIfNeeded()
        return analyze(controller.view, screen: screen, width: size.width, category: category)
    }

    /// Audits an already hosted view tree rooted at `root`.
    @MainActor
    public static func analyze(
        _ root: UIView,
        screen: String,
        width: CGFloat? = nil,
        category: UIContentSizeCategory? = nil
    ) -> AccessibilityAuditReport {
        var report = AccessibilityAuditReport(
            screen: screen,
            width: width ?? root.bounds.width,
            category: category.map(categoryName) ?? "inherited"
        )
        let views = allViews(root)
        let rootBounds = root.bounds

        // 1. Text truncation / clipping.
        for view in views where isVisible(view, root: root) {
            if let label = view as? UILabel {
                if hasAncestor(label, ofType: UIButton.self) { continue }
                if hasAncestor(label, ofType: UITextField.self) || hasAncestor(label, ofType: UITextView.self) {
                    continue
                }
                if let problem = labelTruncation(label, root: root) {
                    report.truncations.append(problem)
                }
            } else if let button = view as? UIButton {
                if let problem = buttonTruncation(button, root: root) {
                    report.truncations.append(problem)
                }
            }
        }

        // 2. Hit targets (controls, tappable cells, text views and tap recognizers).
        let interactive = interactiveViews(root)
        for view in interactive where isVisible(view, root: root) {
            let frame = view.convert(view.bounds, to: root)
            if frame.width + 0.5 < 44 || frame.height + 0.5 < 44 {
                let name = describe(view)
                report.hitTargetViolations.append(
                    "\(name) \(fmt(frame.width))x\(fmt(frame.height)) < 44")
            }
        }
        for cell in views.compactMap({ $0 as? UITableViewCell }) where isVisible(cell, root: root) {
            let frame = cell.convert(cell.bounds, to: root)
            if cell.selectionStyle != .none,
               frame.width + 0.5 < 44 || frame.height + 0.5 < 44 {
                report.hitTargetViolations.append("cell \(fmt(frame.width))x\(fmt(frame.height)) < 44")
            }
        }
        for cell in views.compactMap({ $0 as? UICollectionViewCell }) where isVisible(cell, root: root) {
            let frame = cell.convert(cell.bounds, to: root)
            if frame.width + 0.5 < 44 || frame.height + 0.5 < 44 {
                report.hitTargetViolations.append("collectionCell \(fmt(frame.width))x\(fmt(frame.height)) < 44")
            }
        }

        // 3. Horizontal overflow outside the root, ignoring horizontal scroll content.
        for view in views where view !== root && isVisible(view, root: root) {
            if isInHorizontalScroll(view) { continue }
            let frame = view.convert(view.bounds, to: root)
            if frame.minX < -1 || frame.maxX > rootBounds.width + 1 {
                report.horizontalOverflows.append(
                    "\(describe(view)) x=\(fmt(frame.minX))..\(fmt(frame.maxX)) root=\(fmt(rootBounds.width))")
            }
        }

        // 4. Sibling overlap between text / interactive content views.
        for superview in views {
            let children = superview.subviews.filter { isVisible($0, root: root) && isOverlapContent($0) }
            guard children.count > 1 else { continue }
            for i in 0..<children.count {
                for j in (i + 1)..<children.count {
                    let a = children[i], b = children[j]
                    let fa = a.convert(a.bounds, to: superview)
                    let fb = b.convert(b.bounds, to: superview)
                    let intersection = fa.intersection(fb)
                    if !intersection.isNull && intersection.width > 1 && intersection.height > 1 {
                        if isPlaceholderOverlay(a, b) || isTextAccessoryOverlay(a, b) { continue }
                        report.overlaps.append(
                            "\(describe(a)) overlaps \(describe(b)) "
                                + "by \(fmt(intersection.width))x\(fmt(intersection.height))")
                    }
                }
            }
        }

        // 5. VoiceOver: interactive elements need names; containers must not swallow children.
        let voiceOverTargets = allViews(root).filter { view in
            guard isVisible(view, root: root), isUserInteractionEnabled(view, root: root),
                  !isSystemPrivateView(view) else { return false }
            let isInteractive = view is UIControl || view is UITextView || hasTapRecognizer(view)
            guard isInteractive else { return false }
            if isInUIControl(view) {
                guard view.isAccessibilityElement else { return false }
                return view is UIButton || view is UISwitch || view is UITextField || view is UITextView
                    || view is UISegmentedControl || view is UIStepper || view is UISlider
            }
            if !view.isAccessibilityElement && hasInteractiveChild(view, root: root) { return false }
            return true
        }
        for view in voiceOverTargets {
            if effectiveLabel(view).isEmpty {
                report.voiceOverViolations.append("missing label: \(describe(view))")
            }
        }
        for cell in views.compactMap({ $0 as? UITableViewCell }) where isVisible(cell, root: root) {
            if cell.selectionStyle != .none, effectiveLabel(cell).isEmpty, cell.accessibilityElementCount() > 0 {
                report.voiceOverViolations.append("missing cell label: \(describe(cell))")
            }
        }
        let tapTargets = views.filter {
            hasTapRecognizer($0) && isVisible($0, root: root)
                && !isInUIControl($0) && !isSystemPrivateView($0)
        }
        for view in tapTargets where effectiveLabel(view).isEmpty {
            report.voiceOverViolations.append("missing tap label: \(describe(view))")
        }
        for view in views where isVisible(view, root: root) && view.isAccessibilityElement {
            let descendants = allViews(view).dropFirst()
            if let child = descendants.first(where: {
                isVisible($0, root: root)
                    && ($0 is UIControl || $0 is UITextField || $0 is UITextView || hasTapRecognizer($0))
                    && isUserInteractionEnabled(upTo: view, of: $0)
                    && !isSystemPrivateView($0)
            }) {
                report.voiceOverViolations.append(
                    "container is one element with interactive child \(describe(child)): \(describe(view))")
            }
        }
        return report
    }

    // MARK: - Rules

    @MainActor
    private static func labelTruncation(_ label: UILabel, root: UIView) -> String? {
        let text = label.text ?? label.attributedText?.string ?? ""
        if text.isEmpty { return nil }
        let width = label.bounds.width
        if width < 1 || label.bounds.height < 1 { return nil }
        let font = label.font ?? UIFont.preferredFont(forTextStyle: .body)
        let lineMode = label.lineBreakMode
        let singleLineOnly = label.numberOfLines == 1
        if singleLineOnly {
            let natural = (text as NSString).size(withAttributes: [.font: font])
            if natural.width > width + 1.5 {
                return "label \"\(preview(text))\" needs \(fmt(natural.width))pt width, has \(fmt(width))pt"
            }
            let fittedHeight = label.sizeThatFits(
                CGSize(width: width, height: .greatestFiniteMagnitude)).height
            if fittedHeight > label.bounds.height + 1.5 {
                return "label \"\(preview(text))\" needs \(fmt(fittedHeight))pt height, has \(fmt(label.bounds.height))pt"
            }
        } else {
            let fitted = label.sizeThatFits(
                CGSize(width: width, height: .greatestFiniteMagnitude))
            if fitted.height > label.bounds.height + 1.5 {
                return "label \"\(preview(text))\" needs \(fmt(fitted.height))pt height, has \(fmt(label.bounds.height))pt"
            }
            if fitted.width > width + 1.5 && label.numberOfLines == 0 {
                return "label \"\(preview(text))\" needs \(fmt(fitted.width))pt width, has \(fmt(width))pt"
            }
        }
        return clippedByAncestor(label, root: root).map { "label \"\(preview(text))\" \($0)" }
    }

    @MainActor
    private static func buttonTruncation(_ button: UIButton, root: UIView) -> String? {
        let title = button.configuration?.title ?? button.title(for: .normal) ?? button.titleLabel?.text ?? ""
        if title.isEmpty { return nil }
        if let label = button.titleLabel {
            if !isVisible(label, root: root) { return nil }
            let width = label.bounds.width
            let height = label.bounds.height
            if width >= 1, height >= 1 {
                let natural = button.configuration?.titleLineBreakMode == .byWordWrapping
                    ? label.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude))
                    : (title as NSString).size(withAttributes: [.font: label.font ?? UIFont.preferredFont(forTextStyle: .body)])
                let fits = natural.height <= height + 1.5
                    && natural.width <= max(width, button.bounds.width) + 1.5
                if !fits {
                    return "button \"\(preview(title))\" title needs "
                        + "\(fmt(natural.width))x\(fmt(natural.height))pt, label has \(fmt(width))x\(fmt(height))pt"
                }
                if label.frame.minX < -1 || label.frame.maxX > button.bounds.width + 1
                    || label.frame.minY < -1 || label.frame.maxY > button.bounds.height + 1 {
                    return "button \"\(preview(title))\" title frame \(fmt(label.frame.minX))..\(fmt(label.frame.maxX))"
                        + " x \(fmt(label.frame.minY))..\(fmt(label.frame.maxY)) escapes button "
                        + "\(fmt(button.bounds.width))x\(fmt(button.bounds.height))pt"
                }
            }
        }
        return clippedByAncestor(button, root: root).map { "button \"\(preview(title))\" \($0)" }
    }

    @MainActor
    private static func clippedByAncestor(_ view: UIView, root: UIView) -> String? {
        var ancestor = view.superview
        while let current = ancestor, current !== root {
            if current is UIScrollView { break }
            if current.clipsToBounds || current.layer.masksToBounds {
                let rect = view.convert(view.bounds, to: current)
                let bounds = current.bounds
                if rect.minX < -1 || rect.maxX > bounds.width + 1
                    || rect.minY < -1 || rect.maxY > bounds.height + 1 {
                    return "clipped by \(describe(current)): "
                        + "\(fmt(rect.minX))..\(fmt(rect.maxX)) x \(fmt(rect.minY))..\(fmt(rect.maxY)) "
                        + "outside \(fmt(bounds.width))x\(fmt(bounds.height))"
                }
            }
            ancestor = current.superview
        }
        return nil
    }

    @MainActor
    private static func interactiveViews(_ root: UIView) -> [UIView] {
        var result: [UIView] = []
        var seen = Set<ObjectIdentifier>()
        for view in allViews(root) {
            guard view.isUserInteractionEnabled else { continue }
            let isInteractive = view is UIControl || view is UITextView || hasTapRecognizer(view)
            guard isInteractive else { continue }
            if view is UIRefreshControl || isSystemPrivateView(view) { continue }
            // A control inside another control (e.g. UISwitch inside ShinSwitch)
            // is covered by the outer 44 pt control for hit-target geometry.
            if isInUIControl(view) { continue }
            let id = ObjectIdentifier(view)
            if seen.insert(id).inserted { result.append(view) }
        }
        return result
    }

    private static func isInUIControl(_ view: UIView) -> Bool {
        var current = view.superview
        while let candidate = current {
            if candidate is UIControl { return true }
            if candidate is UIScrollView { return false }
            current = candidate.superview
        }
        return false
    }

    @MainActor
    private static func isUserInteractionEnabled(_ view: UIView, root: UIView) -> Bool {
        var current: UIView? = view
        while let candidate = current {
            if !candidate.isUserInteractionEnabled { return false }
            if candidate === root { break }
            current = candidate.superview
        }
        return true
    }

    @MainActor
    private static func hasInteractiveChild(_ view: UIView, root: UIView) -> Bool {
        allViews(view).dropFirst().contains { child in
            isVisible(child, root: root) && isUserInteractionEnabled(child, root: root)
                && (child is UIControl || child is UITextView || hasTapRecognizer(child))
                && !isSystemPrivateView(child)
        }
    }

    private static func isUserInteractionEnabled(upTo ancestor: UIView, of view: UIView) -> Bool {
        var current: UIView? = view
        while let candidate = current, candidate !== ancestor {
            if !candidate.isUserInteractionEnabled { return false }
            current = candidate.superview
        }
        return true
    }

    private static func isSystemPrivateView(_ view: UIView) -> Bool {
        let name = NSStringFromClass(type(of: view))
        if name.hasPrefix("_") || name.contains("FloatingBar") || name.contains("HostingView") {
            return true
        }
        if name.hasPrefix("UI") {
            switch view {
            case is UIButton, is UISwitch, is UISegmentedControl, is UIStepper, is UISlider,
                 is UITextField, is UITextView:
                return false
            default:
                return true
            }
        }
        return false
    }

    private static func hasTapRecognizer(_ view: UIView) -> Bool {
        (view.gestureRecognizers ?? []).contains {
            ($0 is UITapGestureRecognizer || $0 is UILongPressGestureRecognizer) && $0.isEnabled
        }
    }

    private static func effectiveLabel(_ view: UIView) -> String {
        if let label = view.accessibilityLabel?.trimmingCharacters(in: .whitespacesAndNewlines), !label.isEmpty {
            return label
        }
        if let button = view as? UIButton, let title = button.configuration?.title ?? button.title(for: .normal) {
            return title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let cell = view as? UITableViewCell {
            if let label = cell.textLabel?.text ?? (cell.contentConfiguration as? UIListContentConfiguration)?.text {
                return label.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        if let textField = view as? UITextField {
            if let placeholder = textField.placeholder, !placeholder.isEmpty { return placeholder }
        }
        if let textView = view as? UITextView, textView.isEditable || textView.isSelectable {
            return textView.text.isEmpty ? "" : ""
        }
        return ""
    }

    private static func isPlaceholderOverlay(_ a: UIView, _ b: UIView) -> Bool {
        func placeholderLabel(_ view: UIView) -> Bool {
            guard let label = view as? UILabel else { return false }
            if label.accessibilityIdentifier?.lowercased().contains("placeholder") == true { return true }
            return !label.isAccessibilityElement && (label.text ?? "").localizedCaseInsensitiveContains("type")
        }
        let aInput = a is UITextView || a is UITextField
        let bInput = b is UITextView || b is UITextField
        return (aInput && placeholderLabel(b)) || (bInput && placeholderLabel(a))
    }

    @MainActor
    private static func isTextAccessoryOverlay(_ a: UIView, _ b: UIView) -> Bool {
        guard let button = (a as? UIButton ?? b as? UIButton) else { return false }
        let other = (a is UIButton) ? b : a
        guard other is UITextField || other is UITextView else { return false }
        let buttonFrame = button.convert(button.bounds, to: other)
        return other.bounds.insetBy(dx: -1, dy: -1).contains(buttonFrame)
    }

    private static func isOverlapContent(_ view: UIView) -> Bool {
        if let label = view as? UILabel {
            return !(label.text ?? label.attributedText?.string ?? "").isEmpty
                && !hasAncestor(label, ofType: UIButton.self)
        }
        if view is UIControl || view is UITextField || view is UITextView { return true }
        return false
    }

    private static func isInHorizontalScroll(_ view: UIView) -> Bool {
        var current = view.superview
        while let candidate = current {
            if candidate is UITextField || candidate is UITextView { return true }
            if let scroll = candidate as? UIScrollView,
               scroll.contentSize.width > scroll.bounds.width + 1 {
                return true
            }
            current = candidate.superview
        }
        return false
    }

    private static func hasAncestor<T: UIView>(_ view: UIView, ofType: T.Type) -> Bool {
        var current = view.superview
        while let candidate = current {
            if candidate is T { return true }
            current = candidate.superview
        }
        return false
    }

    @MainActor
    private static func isVisible(_ view: UIView, root: UIView) -> Bool {
        if view.isHidden || view.alpha <= 0.01 { return false }
        var current = view.superview
        while let candidate = current {
            if candidate.isHidden || candidate.alpha <= 0.01 { return false }
            if candidate === root { break }
            current = candidate.superview
        }
        return view.bounds.width > 0.5 && view.bounds.height > 0.5
    }

    private static func allViews(_ root: UIView) -> [UIView] {
        var result: [UIView] = []
        var stack: [UIView] = [root]
        while let view = stack.popLast() {
            result.append(view)
            stack.append(contentsOf: view.subviews)
        }
        return result
    }

    private static func describe(_ view: UIView) -> String {
        var name = String(describing: type(of: view))
        if let identifier = view.accessibilityIdentifier, !identifier.isEmpty {
            name += "#\(identifier)"
        }
        if let label = view as? UILabel {
            let text = label.text ?? label.attributedText?.string ?? ""
            if !text.isEmpty { name += " \"\(preview(text))\"" }
        } else if let button = view as? UIButton {
            let title = button.configuration?.title ?? button.title(for: .normal) ?? ""
            if !title.isEmpty { name += " \"\(preview(title))\"" }
            else if let label = button.accessibilityLabel, !label.isEmpty { name += " \"\(preview(label))\"" }
        } else if let control = view as? UIControl {
            if let label = control.accessibilityLabel, !label.isEmpty { name += " \"\(preview(label))\"" }
        }
        return name
    }

    private static func preview(_ text: String) -> String {
        let flattened = text.replacingOccurrences(of: "\n", with: " ")
        return flattened.count > 42 ? String(flattened.prefix(39)) + "…" : flattened
    }

    private static func fmt(_ value: CGFloat) -> String {
        String(format: "%.1f", Double(value))
    }

    private static func categoryName(_ category: UIContentSizeCategory) -> String {
        switch category {
        case .accessibilityExtraLarge: return "AX3"
        case .accessibilityExtraExtraLarge: return "AX4"
        case .accessibilityExtraExtraExtraLarge: return "AX5"
        default: return category.rawValue
        }
    }
    /// Runs the 320 pt + 393 pt AX3/AX5 matrix for one screen.
    @MainActor
    public static func matrix(
        _ screen: String,
        sizes: [CGSize] = [CGSize(width: 320, height: 852), HostRender.Device.iPhone.size],
        categories: [UIContentSizeCategory] = [.accessibilityExtraLarge, .accessibilityExtraExtraExtraLarge],
        theme: HostRender.Theme = .dark,
        make: @MainActor () -> UIViewController
    ) -> [AccessibilityAuditReport] {
        var reports: [AccessibilityAuditReport] = []
        for category in categories {
            for size in sizes {
                let report = run(make(), screen: screen, size: size, theme: theme, category: category)
                print(report.summary)
                if !report.isClean { print(report.detail()) }
                reports.append(report)
            }
        }
        return reports
    }
}

#endif
