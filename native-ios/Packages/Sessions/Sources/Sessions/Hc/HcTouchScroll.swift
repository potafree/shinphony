import Foundation

public enum HcTouchScrollAction: Equatable, Sendable {
    case wheelReports
    case scrollback
    case none
    case selectLink
}

public enum HcTouchScroll {
    public static func action(
        alternate: Bool, reportsWheel: Bool, hasHistory: Bool, longPress: Bool
    ) -> HcTouchScrollAction {
        if longPress, reportsWheel { return .selectLink }
        if alternate, reportsWheel { return .wheelReports }
        return hasHistory ? .scrollback : .none
    }

    public static func sgrWheel(down: Bool, x: Int, y: Int) -> Data {
        Data("\u{1b}[<\(down ? 65 : 64);\(x);\(y)M".utf8)
    }
}
