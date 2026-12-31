/// A rectangle in points; the shell's geometry type that does not need UIKit.
public struct ShellRect: Sendable, Hashable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var maxX: Double { x + width }
    public var maxY: Double { y + height }
    public var isVertical: Bool { height > width }

    public func intersects(_ other: ShellRect) -> Bool {
        x < other.maxX && other.x < maxX && y < other.maxY && other.y < maxY
    }

    public func intersection(_ other: ShellRect) -> ShellRect? {
        let left = max(x, other.x)
        let top = max(y, other.y)
        let right = min(maxX, other.maxX)
        let bottom = min(maxY, other.maxY)
        guard right > left, bottom > top else { return nil }
        return ShellRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

public struct ShellSidebarSplit: Sendable, Hashable {
    public var sidebar: Double
    public var gap: Double

    public init(sidebar: Double, gap: Double) {
        self.sidebar = sidebar
        self.gap = gap
    }
}

/// Fold (hinge) geometry (M06): folds arrive in screen coordinates; controls stay off every fold.
public enum ShellFold {
    public static func local(_ screenFolds: [ShellRect], windowFrame: ShellRect) -> [ShellRect] {
        screenFolds.compactMap { fold in
            fold.intersection(windowFrame).map {
                ShellRect(x: $0.x - windowFrame.x, y: $0.y - windowFrame.y, width: $0.width, height: $0.height)
            }
        }
    }

    public static func bookSidebar(folds: [ShellRect], left: Double, width: Double) -> ShellSidebarSplit? {
        guard let fold = folds.first(where: { $0.isVertical && $0.x > left && $0.maxX < left + width }) else {
            return nil
        }
        return ShellSidebarSplit(sidebar: fold.x - left, gap: fold.width)
    }

    public static func topRegionHeight(height: Double, folds: [ShellRect]) -> Double? {
        folds.first { !$0.isVertical && $0.y > 0 && $0.y < height }?.y
    }

    public static func headerSlots(width: Double, top: Double, height: Double, folds: [ShellRect]) -> [ShellRect] {
        let row = ShellRect(x: 0, y: top, width: width, height: height)
        let blocked = folds.compactMap { $0.intersection(row) }.sorted { $0.x < $1.x }
        var slots: [ShellRect] = []
        var cursor = 0.0
        for fold in blocked {
            if fold.x > cursor {
                slots.append(ShellRect(x: cursor, y: top, width: fold.x - cursor, height: height))
            }
            cursor = max(cursor, fold.maxX)
        }
        if cursor < width {
            slots.append(ShellRect(x: cursor, y: top, width: width - cursor, height: height))
        }
        return slots
    }

    public static func widestSlot(_ slots: [ShellRect]) -> ShellRect? {
        slots.reduce(nil) { best, slot in
            guard let best else { return slot }
            return slot.width > best.width ? slot : best
        }
    }
}
