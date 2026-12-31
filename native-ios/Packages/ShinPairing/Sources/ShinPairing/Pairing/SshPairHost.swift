import Foundation
import ShinModels

/// The computer as its authenticated hello describes it.
public struct SshPairHost: Equatable, Sendable {
    public let name: String
    public let address: String
    public let port: Int
    public let username: String
    public let pins: Set<String>
    public let helperHash: String
    public let message: PairMessage

    public static func verify(_ invitation: SshPairInvitation, hello: PairMessage) throws -> SshPairHost {
        let values = try invitation.open(hello, kind: "hello")
        if invitation.mode == .qr, PairEncoding.hash(hello.payload) != invitation.helloHash {
            throw PairingError.hostMismatch
        }
        func text(_ value: JSONValue, _ limit: Int) -> String? {
            guard case let .string(string) = value, !string.isEmpty, string.utf16.count <= limit,
                  string.range(of: "[\\x00-\\x1f\\x7f]", options: .regularExpression) == nil
            else { return nil }
            return string
        }
        guard values.count == 8,
              let name = text(values[0], 80),
              let address = text(values[1], 253), address.range(of: "[ /@]", options: .regularExpression) == nil,
              case let .int(port) = values[2], (1...65535).contains(port),
              let username = text(values[3], 64),
              case let .array(pinValues) = values[4], (1...4).contains(pinValues.count),
              case let .string(helperHash) = values[5], helperHash.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil,
              values[6] == .string(invitation.mode.rawValue),
              values[7] == .int(Int(invitation.expires))
        else { throw PairingError.invalidHostDetails }
        var pins: Set<String> = []
        for pin in pinValues {
            guard case let .string(value) = pin, value.range(of: "^SHA256:[A-Za-z0-9+/]{43}$", options: .regularExpression) != nil else {
                throw PairingError.invalidHostDetails
            }
            pins.insert(value)
        }
        return SshPairHost(name: name, address: address, port: port, username: username, pins: pins, helperHash: helperHash, message: hello)
    }
}
