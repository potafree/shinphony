public enum ShellIdiom: Sendable, Hashable {
    case phone
    case pad
    case other
}

public enum ShellSizeClass: Sendable, Hashable {
    case compact
    case regular
    case unspecified
}

public enum ShellContainer: Sendable, Hashable {
    case navigationStack
    case splitView
}

public enum ShellSplitBehavior: Sendable, Hashable {
    case collapsed
    case sidebarAndContent
}

public enum ShellColumn: Sendable, Hashable {
    case list
    case content
}

public struct ShellSize: Sendable, Hashable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// Which container the shell uses and how the split view collapses.
public enum ShellLayout {
    public static func container(for idiom: ShellIdiom) -> ShellContainer {
        idiom == .phone ? .navigationStack : .splitView
    }

    /// Screen-size-aware container selection (#882): foldable phones (iPhone Duo unfolded 951x669) expand into
    /// `.splitView`, while slab phones (short edge <= 440pt) stay on `.navigationStack`.
    public static func container(for idiom: ShellIdiom, screenSize: ShellSize) -> ShellContainer {
        if idiom != .phone { return .splitView }
        let shortEdge = min(screenSize.width, screenSize.height)
        let longEdge = max(screenSize.width, screenSize.height)
        if shortEdge >= 600, longEdge >= 700 { return .splitView }
        return .navigationStack
    }

    public static func splitBehavior(horizontalSizeClass: ShellSizeClass) -> ShellSplitBehavior {
        horizontalSizeClass == .compact ? .collapsed : .sidebarAndContent
    }

    public static func isCollapsed(container: ShellContainer, horizontalSizeClass: ShellSizeClass) -> Bool {
        switch container {
        case .navigationStack: true
        case .splitView: splitBehavior(horizontalSizeClass: horizontalSizeClass) == .collapsed
        }
    }

    public static func topColumnWhenCollapsing(contentShowsSession: Bool) -> ShellColumn {
        contentShowsSession ? .content : .list
    }
}
