import TerminalCore

public enum ScreenBuffer: Equatable {
    case primary, alternate
}

public struct MouseMode: Equatable {
    public var tracking: MouseTracking
    public var alternateScroll: Bool

    public init(tracking: MouseTracking = .none, alternateScroll: Bool = true) {
        self.tracking = tracking
        self.alternateScroll = alternateScroll
    }

    public var reportsWheel: Bool {
        switch tracking {
        case .normal, .button, .any: return true
        case .none, .x10: return false
        }
    }
}

public enum ScrollSource: Equatable {
    case plain, hc
}

public enum ScrollRoute: Equatable {
    case scrollback, arrows, wheelReports
}

public enum ScrollRouter {
    public static func route(screen: ScreenBuffer, mouseMode: MouseMode, source: ScrollSource) -> ScrollRoute {
        switch screen {
        case .primary:
            if source == .hc { return .scrollback }
            return mouseMode.reportsWheel ? .wheelReports : .scrollback
        case .alternate:
            if mouseMode.reportsWheel { return .wheelReports }
            return mouseMode.alternateScroll ? .arrows : .scrollback
        }
    }
}
