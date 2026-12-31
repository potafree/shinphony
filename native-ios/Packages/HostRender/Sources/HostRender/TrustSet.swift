#if canImport(UIKit)
import UIKit

extension HostRender {
    public struct TrustVariant: Sendable {
        public let device: Device
        public let theme: Theme
        public let category: UIContentSizeCategory
    }

    public struct TrustSnapshot {
        public let view: ReferenceView
        public let variant: TrustVariant
        public let png: Data
        public let geometry: [String: Geometry]

        public var name: String {
            "\(view.rawValue)-\(variant.device.name)-\(variant.theme.rawValue)-\(variant.category.rawValue)"
        }

        /// Writes `<name>.png` and `<name>.json` (identifier → frame and baseline, in points) into `directory`.
        public func write(to directory: URL) throws {
            try HostRender.write(png, name: name, to: directory)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let document = TrustDocument(view: view.rawValue, device: variant.device.name, theme: variant.theme.rawValue,
                                         category: variant.category.rawValue, platform: HostRender.platformName,
                                         size: variant.device.size, geometry: geometry)
            try encoder.encode(document).write(to: directory.appendingPathComponent(name).appendingPathExtension("json"),
                                               options: .atomic)
        }
    }

    struct TrustDocument: Codable {
        let view: String
        let device: String
        let theme: String
        let category: String
        let platform: String
        let size: CGSize
        let geometry: [String: Geometry]
    }

    public static let trustVariants: [TrustVariant] = [
        TrustVariant(device: .iPhone, theme: .dark, category: .large),
        TrustVariant(device: .iPhone, theme: .light, category: .accessibilityExtraLarge),
        TrustVariant(device: .iPad, theme: .dark, category: .large),
    ]

    /// The three reference views rendered in every trust variant, with their geometry.
    @MainActor
    public static func trustSet() throws -> [TrustSnapshot] {
        var snapshots: [TrustSnapshot] = []
        for view in ReferenceView.allCases {
            for variant in trustVariants {
                let controller = view.makeViewController()
                let png = try png(of: controller, size: variant.device.size, theme: variant.theme,
                                  contentSizeCategory: variant.category)
                snapshots.append(TrustSnapshot(view: view, variant: variant, png: png, geometry: geometry(of: controller.view)))
            }
        }
        return snapshots
    }
}
#endif
