import CoreGraphics
import Foundation
import ShinL10n
#if canImport(UIKit)
import UIKit
#endif

public enum SelectionMenuItem: Equatable, CaseIterable {
    case copy
    case copyAsOneLine
    case selectAll
    case paste
    case open
    case cleanUpAndCopy

    public var title: String {
        switch self {
        case .copy: L10n.Common.copy
        case .copyAsOneLine: L10n.Terminal.copyAsOneLine
        case .selectAll: L10n.Common.selectAll
        case .paste: L10n.Common.paste
        case .open: L10n.Terminal.selectionOpen
        case .cleanUpAndCopy: L10n.Terminal.cleanUpAndCopy
        }
    }
}

public struct SelectionMenuContext: Equatable {
    public var hasSelection: Bool
    public var selectionIsMultiRow: Bool
    public var clipboardHasText: Bool
    public var hasLink: Bool

    public init(hasSelection: Bool, selectionIsMultiRow: Bool, clipboardHasText: Bool, hasLink: Bool) {
        self.hasSelection = hasSelection
        self.selectionIsMultiRow = selectionIsMultiRow
        self.clipboardHasText = clipboardHasText
        self.hasLink = hasLink
    }
}

public enum SelectionMenu {
    public static func items(for context: SelectionMenuContext) -> [SelectionMenuItem] {
        // No selection (a long press on blank space): Paste first, it is why the menu was opened.
        guard context.hasSelection else { return (context.clipboardHasText ? [.paste] : []) + [.selectAll] }
        var items: [SelectionMenuItem] = []
        if context.hasSelection {
            items.append(.copy)
            if context.selectionIsMultiRow { items.append(.copyAsOneLine) }
            if context.hasLink { items.append(.open) }
            items.append(.selectAll)
        }
        if context.clipboardHasText { items.append(.paste) }
        if context.hasSelection { items.append(.cleanUpAndCopy) }
        return items
    }
}

#if canImport(UIKit)
public enum SelectionMenuBuilder {
    @MainActor
    public static func uiMenu(context: SelectionMenuContext, onSelect: @escaping (SelectionMenuItem) -> Void) -> UIMenu {
        let actions = SelectionMenu.items(for: context).map { item in
            UIAction(title: item.title) { _ in onSelect(item) }
        }
        return UIMenu(title: "", children: actions)
    }
}
#endif

public enum SelectionMenuGeometry {
    public static let gapAboveSelection: Double = 6
    public static let horizontalMargin: Double = 8

    public static func menuFrame(menuSize: CGSize, selectionRect: CGRect, containerSize: CGSize) -> CGRect {
        let width = min(Double(menuSize.width), max(Double(containerSize.width) - 2 * horizontalMargin, 0))
        let height = Double(menuSize.height)
        let aboveY = Double(selectionRect.minY) - gapAboveSelection - height
        let y = aboveY >= 0 ? aboveY : Double(selectionRect.maxY) + gapAboveSelection
        let centeredX = Double(selectionRect.midX) - width / 2
        let maxX = Double(containerSize.width) - horizontalMargin - width
        let x = maxX < horizontalMargin ? horizontalMargin : min(max(centeredX, horizontalMargin), maxX)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

public enum SelectionVisibility: Equatable {
    case hidden
    case loupe
    case menu
}

public struct SelectionPresentation {
    public private(set) var visibility: SelectionVisibility = .hidden
    public init() {}

    public mutating func fingerDown() { visibility = .loupe }
    public mutating func fingerUp(hasSelection: Bool) { visibility = hasSelection ? .menu : .hidden }
    public mutating func handleDragBegan() { visibility = .loupe }
    public mutating func handleDragEnded(hasSelection: Bool) { visibility = hasSelection ? .menu : .hidden }
    public mutating func selectionCleared() { visibility = .hidden }
}

public enum SelectionHandleScroll {
    /// Signed row step for a held finger inside either edge band.
    public static func edgeBandRequest(pointY: Double, viewportHeight: Double, viewportTopRow: Int,
                                       maxTopRow: Int, cellHeight: Double = 20, edgeBand: Double = 40) -> Int {
        let band = min(edgeBand, viewportHeight / 3)
        guard band > 0 else { return 0 }
        let height = max(cellHeight, 1)
        if pointY < band {
            return -min(max(1, Int(((band - max(0, pointY)) / height).rounded(.up))), viewportTopRow)
        }
        if pointY > viewportHeight - band {
            return min(max(1, Int(((min(viewportHeight, pointY) - viewportHeight + band) / height).rounded(.up))),
                       max(0, maxTopRow - viewportTopRow))
        }
        return 0
    }

    public static func scrollRequest(pointY: Double, viewportHeight: Double, viewportTopRow: Int, cellHeight: Double = 20) -> Int {
        let safeCellHeight = max(cellHeight, 1)
        if pointY < 0 {
            return max(Int((pointY / safeCellHeight).rounded(.down)), -viewportTopRow)
        }
        if pointY > viewportHeight {
            return Int(((pointY - viewportHeight) / safeCellHeight).rounded(.down)) + 1
        }
        return 0
    }
}

public enum SelectionGesturePolicy {
    public static func longPressIsLocal(mouseReportingEnabled: Bool) -> Bool { true }
}

public enum SelectionTapOutcome: Equatable {
    case act
    case consumedDismissingSelection
    case selectWord
}

public struct SelectionDismissalTracker {
    public private(set) var hasSelection = false
    public private(set) var doubleClickPending = false

    public init() {}

    public mutating func selectionBecameActive() {
        hasSelection = true
        doubleClickPending = false
    }

    public mutating func tap() -> SelectionTapOutcome {
        if hasSelection {
            hasSelection = false
            doubleClickPending = false
            return .consumedDismissingSelection
        }
        if doubleClickPending {
            doubleClickPending = false
            return .selectWord
        }
        doubleClickPending = true
        return .act
    }

    public mutating func wheelScrolled() { doubleClickPending = false }

    public mutating func cancel() -> [Int] {
        if hasSelection {
            hasSelection = false
            doubleClickPending = false
            return [1]
        }
        return []
    }

    public mutating func endSelection() -> [Int] {
        doubleClickPending = false
        return []
    }
}
