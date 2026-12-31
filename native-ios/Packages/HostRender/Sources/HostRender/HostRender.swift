#if canImport(UIKit)
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Renders a `UIViewController` to PNG off screen (Mac Catalyst on the host, or a simulator) with a fixed size,
/// theme and Dynamic Type category, and reports the geometry of views that carry an `accessibilityIdentifier`.
public enum HostRender {
    public enum Theme: String, CaseIterable, Sendable {
        case light
        case dark

        var interfaceStyle: UIUserInterfaceStyle {
            switch self {
            case .light: return .light
            case .dark: return .dark
            }
        }
    }

    public struct Device: Equatable, Sendable {
        public let name: String
        public let size: CGSize

        public init(name: String, size: CGSize) {
            self.name = name
            self.size = size
        }

        public static let iPhone = Device(name: "iphone", size: CGSize(width: 393, height: 852))
        public static let iPad = Device(name: "ipad", size: CGSize(width: 1024, height: 1366))
    }

    public enum RenderError: Error {
        case emptySize
        case encodingFailed
    }

    public struct Geometry: Equatable, Codable, Sendable {
        public let frame: CGRect
        public let baseline: CGFloat?
    }

    public static let compactWidthLimit: CGFloat = 600

    /// Lays `controller` out at `size` with the given traits and returns it, ready for assertions or rendering.
    @MainActor
    @discardableResult
    public static func host(
        _ controller: UIViewController,
        size: CGSize,
        theme: Theme = .dark,
        contentSizeCategory: UIContentSizeCategory = .large
    ) -> UIViewController {
        #if targetEnvironment(macCatalyst)
        DynamicTypeEmulation.installIfNeeded()
        #endif
        let compact = size.width < compactWidthLimit
        controller.traitOverrides.userInterfaceStyle = theme.interfaceStyle
        controller.traitOverrides.preferredContentSizeCategory = contentSizeCategory
        controller.traitOverrides.horizontalSizeClass = compact ? .compact : .regular
        controller.traitOverrides.verticalSizeClass = .regular
        controller.traitOverrides.displayScale = 2
        controller.loadViewIfNeeded()
        controller.view.frame = CGRect(origin: .zero, size: size)
        controller.updateTraitsIfNeeded()
        controller.view.setNeedsLayout()
        controller.view.layoutIfNeeded()
        layoutTree(controller.view)
        return controller
    }

    /// PNG bytes of `controller` at `size` points, scale 2, opaque, sRGB, without metadata.
    @MainActor
    public static func png(
        of controller: UIViewController,
        size: CGSize,
        theme: Theme = .dark,
        contentSizeCategory: UIContentSizeCategory = .large
    ) throws -> Data {
        guard size.width > 0, size.height > 0 else { throw RenderError.emptySize }
        host(controller, size: size, theme: theme, contentSizeCategory: contentSizeCategory)
        let traits = controller.traitCollection
        let format = UIGraphicsImageRendererFormat(for: traits)
        format.scale = 2
        format.opaque = true
        format.preferredRange = .standard
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let image = renderer.image { context in
            traits.performAsCurrent {
                let background = controller.view.backgroundColor ?? .systemBackground
                background.resolvedColor(with: traits).setFill()
                context.fill(CGRect(origin: .zero, size: size))
                controller.view.layer.render(in: context.cgContext)
            }
        }
        guard let cgImage = image.cgImage else { throw RenderError.encodingFailed }
        return try encodePNG(cgImage)
    }

    /// Writes `data` to `<directory>/<name>.png` and returns the URL.
    @discardableResult
    public static func write(_ data: Data, name: String, to directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name).appendingPathExtension("png")
        try data.write(to: url, options: .atomic)
        return url
    }

    /// The directory named by `HOSTRENDER_OUT`, or nil when renders are not exported.
    public static var outputDirectory: URL? {
        guard let path = ProcessInfo.processInfo.environment["HOSTRENDER_OUT"], !path.isEmpty else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// `catalyst` on the Mac host, `simulator` in the iOS simulator, `device` otherwise.
    public static var platformName: String {
        #if targetEnvironment(macCatalyst)
        return "catalyst"
        #elseif targetEnvironment(simulator)
        return "simulator"
        #else
        return "device"
        #endif
    }

    /// Frames (in `root` coordinates) of every view below `root` with an `accessibilityIdentifier`; labels also report
    /// the first text baseline.
    @MainActor
    public static func geometry(of root: UIView) -> [String: Geometry] {
        var result: [String: Geometry] = [:]
        var stack: [UIView] = [root]
        while let view = stack.popLast() {
            if let identifier = view.accessibilityIdentifier, !identifier.isEmpty, view !== root {
                let frame = view.convert(view.bounds, to: root)
                var baseline: CGFloat?
                if let label = view as? UILabel ?? firstLabel(in: view) {
                    baseline = firstBaseline(of: label, in: root)
                }
                result[identifier] = Geometry(frame: frame, baseline: baseline)
            }
            stack.append(contentsOf: view.subviews)
        }
        return result
    }

    @MainActor
    static func firstBaseline(of label: UILabel, in root: UIView) -> CGFloat {
        let text = label.textRect(forBounds: label.bounds, limitedToNumberOfLines: label.numberOfLines)
        let top = label.bounds.midY - text.height / 2
        let font = label.font ?? .preferredFont(forTextStyle: .body)
        return label.convert(CGPoint(x: 0, y: top + font.ascender), to: root).y
    }

    @MainActor
    static func firstLabel(in view: UIView) -> UILabel? {
        var queue = view.subviews
        while !queue.isEmpty {
            let next = queue.removeFirst()
            if let label = next as? UILabel, !next.isHidden, !(label.text ?? "").isEmpty { return label }
            queue.append(contentsOf: next.subviews)
        }
        return nil
    }

    @MainActor
    static func layoutTree(_ view: UIView) {
        view.layoutIfNeeded()
        for subview in view.subviews { layoutTree(subview) }
    }

    static func encodePNG(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw RenderError.encodingFailed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw RenderError.encodingFailed }
        return data as Data
    }
}
#endif
