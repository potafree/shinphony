import Foundation
import ShinL10n
#if canImport(UIKit)
import UIKit
#endif

public enum TerminalLinkAction: Equatable, CaseIterable {
    case open
    case previewViaSSH
    case openInBrowser
    case copy
    case showInFiles

    public var title: String {
        switch self {
        case .open: L10n.TerminalKit.linkOpen
        case .previewViaSSH: L10n.TerminalKit.linkPreviewViaSsh
        case .openInBrowser: L10n.TerminalKit.linkOpenInBrowser
        case .copy: L10n.TerminalKit.linkCopy
        case .showInFiles: L10n.TerminalKit.linkShowInFiles
        }
    }
}

public enum TerminalLinkActionResult: Equatable {
    case preview(sourceID: String, url: URL)
    case openExternally(URL)
    case copied(String)
    case showInFiles(String)
    case sourceUnavailable
    case unavailable
}

public enum TerminalLinkPreviewPolicy {
    public static func canPreview(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "http",
              let host = components.host, !host.isEmpty,
              !host.contains("%"),
              components.user?.isEmpty != false || components.user == nil,
              components.password == nil || components.password?.isEmpty == true
        else { return false }
        if let user = components.user, !user.isEmpty { return false }
        if !host.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7f }) { return false }
        if host.contains("\\") || host.contains(where: { $0.isWhitespace }) { return false }
        if let port = components.port, !(1...65535).contains(port) { return false }
        return true
    }
}

public enum TerminalLinkMenu {
    public static func items(for link: TerminalLink) -> [TerminalLinkAction] {
        if link.isFileLink {
            return [.open, .copy, .showInFiles]
        }
        var items: [TerminalLinkAction] = []
        if let uri = link.uri, TerminalLinkPreviewPolicy.canPreview(uri) {
            items.append(.previewViaSSH)
        }
        items.append(.openInBrowser)
        items.append(.copy)
        return items
    }
}

public struct TerminalLinkInvocation {
    public var link: TerminalLink
    public var sourceID: String

    public init(link: TerminalLink, sourceID: String) {
        self.link = link
        self.sourceID = sourceID
    }

    public func execute(_ action: TerminalLinkAction,
                        isSourceAvailable: () -> Bool,
                        copy: (String) -> Void) -> TerminalLinkActionResult {
        switch action {
        case .previewViaSSH:
            guard let uri = link.uri, TerminalLinkPreviewPolicy.canPreview(uri) else { return .unavailable }
            guard isSourceAvailable() else { return .sourceUnavailable }
            return .preview(sourceID: sourceID, url: uri)
        case .openInBrowser:
            guard let uri = link.uri, !link.isFileLink else { return .unavailable }
            return .openExternally(uri)
        case .open:
            switch link.activation {
            case .openExternally(let uri): return .openExternally(uri)
            case .showInFiles(let path): return .showInFiles(path)
            case nil: return .unavailable
            }
        case .copy:
            copy(link.copyText)
            return .copied(link.copyText)
        case .showInFiles:
            guard let path = link.showInFilesPath else { return .unavailable }
            return .showInFiles(path)
        }
    }
}

#if canImport(UIKit)
public enum TerminalLinkMenuBuilder {
    @MainActor
    public static func uiMenu(link: TerminalLink, onSelect: @escaping (TerminalLinkAction) -> Void) -> UIMenu {
        let actions = TerminalLinkMenu.items(for: link).map { item in
            UIAction(title: item.title) { _ in onSelect(item) }
        }
        return UIMenu(title: link.text, children: actions)
    }
}
#endif
