import Foundation

public struct TreeTmuxPane: Equatable, Sendable {
    public var sessionName: String
    public var windowIndex: Int
    public var index: Int
    public var command: String?
    public var directory: String?
    public var active: Bool

    public init(sessionName: String, windowIndex: Int, index: Int, command: String? = nil, directory: String? = nil, active: Bool = false) {
        self.sessionName = sessionName
        self.windowIndex = windowIndex
        self.index = index
        self.command = command
        self.directory = directory
        self.active = active
    }
}

public struct TreeTmuxWindow: Equatable, Sendable {
    public var sessionName: String
    public var index: Int
    public var name: String
    public var active: Bool
    public var paneCount: Int
    public var panes: [TreeTmuxPane]

    public init(sessionName: String, index: Int, name: String, active: Bool, paneCount: Int, panes: [TreeTmuxPane] = []) {
        self.sessionName = sessionName
        self.index = index
        self.name = name
        self.active = active
        self.paneCount = paneCount
        self.panes = panes
    }

    public func withPanes(_ panes: [TreeTmuxPane]) -> TreeTmuxWindow {
        TreeTmuxWindow(
            sessionName: sessionName, index: index, name: name,
            active: active, paneCount: paneCount, panes: panes)
    }
}

public let treeTmuxPanesMarker = "__SHINPHONY_PANES_V1__"

private func tmuxWindowFromFields(_ fields: [String]) -> TreeTmuxWindow? {
    guard fields.count >= 5, !fields[0].isEmpty, let index = Int(fields[1]) else { return nil }
    let name = fields[2].trimmingCharacters(in: .whitespacesAndNewlines)
    return TreeTmuxWindow(
        sessionName: fields[0], index: index, name: name,
        active: fields[3] == "1", paneCount: Int(fields[4]) ?? 1)
}

private func tmuxPaneFromFields(_ fields: [String]) -> TreeTmuxPane? {
    guard fields.count >= 7, !fields[0].isEmpty,
          let windowIndex = Int(fields[1]), let index = Int(fields[2]) else { return nil }
    let command = fields[3].isEmpty ? nil : fields[3]
    let directory = fields[4].isEmpty ? nil : fields[4]
    return TreeTmuxPane(
        sessionName: fields[0], windowIndex: windowIndex, index: index,
        command: command, directory: directory, active: fields[5] == "1")
}

public func parseTmuxTree(_ output: String) -> [TreeTmuxWindow] {
    var bySession: [String: [String: TreeTmuxWindow]] = [:]
    var sessionOrder: [String] = []
    var panes: [TreeTmuxPane] = []
    var inPanes = false
    for raw in output.replacingOccurrences(of: "\r", with: "").split(separator: "\n", omittingEmptySubsequences: false) {
        let line = String(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        if line.isEmpty { continue }
        if line == treeTmuxPanesMarker {
            inPanes = true
            continue
        }
        let fields = line.components(separatedBy: "__SHINPHONY_FIELD__")
        if inPanes {
            if let pane = tmuxPaneFromFields(fields) { panes.append(pane) }
        } else if let window = tmuxWindowFromFields(fields) {
            if bySession[window.sessionName] == nil {
                sessionOrder.append(window.sessionName)
                bySession[window.sessionName] = [:]
            }
            let key = "\(window.index)"
            if bySession[window.sessionName]?[key] == nil {
                bySession[window.sessionName]?[key] = window
            }
        }
    }
    var result: [TreeTmuxWindow] = []
    for session in sessionOrder {
        for window in (bySession[session] ?? [:]).values {
            result.append(window.withPanes(panes.filter {
                $0.sessionName == window.sessionName && $0.windowIndex == window.index
            }))
        }
    }
    return result.sorted {
        $0.sessionName != $1.sessionName ? $0.sessionName < $1.sessionName : $0.index < $1.index
    }
}
