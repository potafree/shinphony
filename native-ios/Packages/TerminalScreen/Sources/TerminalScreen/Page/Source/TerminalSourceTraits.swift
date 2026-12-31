import Foundation
import Sessions
import ShinModels
import TerminalUI

/// What the terminal page needs to know about the source behind a session.
public struct TerminalSourceTraits: Equatable {
    /// The remote runs its own terminal emulator and answers queries itself (M96).
    public var answersTerminalQueries: Bool
    /// The remote keeps the screen; the app writes no local text into it (M97).
    public var ownsScreen: Bool
    public var scrollSource: ScrollSource

    public init(answersTerminalQueries: Bool, ownsScreen: Bool, scrollSource: ScrollSource) {
        self.answersTerminalQueries = answersTerminalQueries
        self.ownsScreen = ownsScreen
        self.scrollSource = scrollSource
    }

    /// From the running source and the session's attach target.
    public init(source: any RemoteTerminalSource, manager: RemoteSessionManager?) {
        self.init(
            answersTerminalQueries: source.answersTerminalQueries, ownsScreen: source.ownsScreen,
            scrollSource: manager == .hc ? .hc : .plain)
    }

    /// From the session's attach target alone, before its source exists. Rex is the remote that answers queries and
    /// keeps the screen.
    public init(manager: RemoteSessionManager?) {
        self.init(
            answersTerminalQueries: manager == .rex, ownsScreen: manager == .rex,
            scrollSource: manager == .hc ? .hc : .plain)
    }

    /// The terminal view's options for this source. The page draws its own key bar.
    public var viewConfiguration: TerminalViewConfiguration {
        TerminalViewConfiguration(
            forwardsQueryReplies: !answersTerminalQueries, showsKeyBar: false, scrollSource: scrollSource,
            coalescesWheelUntilOutput: scrollSource == .hc)
    }
}
