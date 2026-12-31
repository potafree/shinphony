import Foundation
import ShinL10n

/// A relay or client failure, named by a short code (`http_401`, `invalid_response`, `busy` is never used).
/// Carries no credential, token or response body.
public struct RelayError: Error, Equatable, Sendable, CustomStringConvertible {
    public let code: String

    public init(_ code: String) {
        self.code = code
    }

    public var description: String { L10n.Logic.relayUnavailable(code) }
}

/// Setting up or pairing is not authorized for this relay configuration.
public struct ProRequiredError: Error, Equatable, Sendable, CustomStringConvertible {
    public init() {}
    public var description: String { L10n.Logic.relayUnavailable("authorization_required") }
}
