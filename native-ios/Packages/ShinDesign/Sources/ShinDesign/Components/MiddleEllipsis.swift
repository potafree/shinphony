import Foundation

/// Shortens a path in the middle, keeping the start and the last component (`/Users/me/…/workspace`).
public enum ShinMiddleEllipsis {
    public static func shown(_ text: String, fits: (String) -> Bool) -> String {
        if fits(text) { return text }
        let chars = Array(text)
        var slash = -1
        if chars.count >= 2 {
            for index in stride(from: chars.count - 2, through: 0, by: -1) {
                if chars[index] == "/" { slash = index; break }
            }
        }
        let minTail = slash > 0 ? chars.count - slash : (chars.count + 2) / 3
        var tail = minTail
        while true {
            var lo = 0
            var hi = chars.count - tail - 1
            var best = -1
            while lo <= hi {
                let mid = (lo + hi) / 2
                let candidate = String(chars[0..<mid]) + "…" + String(chars[(chars.count - tail)..<chars.count])
                if fits(candidate) {
                    best = mid
                    lo = mid + 1
                } else {
                    hi = mid - 1
                }
            }
            if best >= 0 {
                return String(chars[0..<best]) + "…" + String(chars[(chars.count - tail)..<chars.count])
            }
            if tail <= 1 { break }
            tail = tail == minTail ? minTail / 2 : tail - 1
            if tail < 1 { break }
        }
        return "…"
    }
}
