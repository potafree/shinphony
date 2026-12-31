#if canImport(UIKit)
import UIKit

/// One row of the list page and the page it opens.
public struct ShellEntry {
    public let id: String
    public let title: String
    public let systemImage: String
    public let makeContent: @MainActor () -> UIViewController

    public init(id: String, title: String, systemImage: String, makeContent: @escaping @MainActor () -> UIViewController) {
        self.id = id
        self.title = title
        self.systemImage = systemImage
        self.makeContent = makeContent
    }
}
#endif
