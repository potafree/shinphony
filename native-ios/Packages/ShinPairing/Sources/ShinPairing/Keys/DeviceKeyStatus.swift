import Foundation
import ShinAuth
import ShinModels

/// The SSH login state of one saved connection, from its profile and its migration record. Only a complete record for
/// this exact target and key claims ready.
public enum DeviceKeyStatus: String, Equatable, Sendable {
    case cleanupPending = "Cleanup pending"
    case removalPending = "Removal pending"
    case ready = "Ready"
    case targetReady = "Target ready"
    case finishSetup = "Finish setup"
    case connectionSetupNeeded = "Connection setup needed"
    case notSetUp = "Not set up"
    case notSupported = "Not supported"

    public init(_ server: ServerProfile, record: [String: JSONValue]?, supported: Bool) {
        let matches = record?["target"] == .string(DeviceKeyRoute.targetText(server))
        let deviceKey = server.authMethod == .sshKey && (server.identityKeyId.map { DeviceKeyID($0) != nil } ?? false)
        if matches, DeviceKeyRecord.needsLocalCleanup(record) {
            self = .cleanupPending
        } else if matches, DeviceKeyRecord.removalInProgress(record) {
            self = .removalPending
        } else if deviceKey {
            let complete = matches && record?["phase"] == .string("complete")
                && record?["keyId"] == server.identityKeyId.map(JSONValue.string)
            self = complete ? (server.jumpChain.isEmpty ? .ready : .targetReady) : .finishSetup
        } else if !DeviceKeyRoute.canSetUp(server) {
            self = .connectionSetupNeeded
        } else {
            self = supported ? .notSetUp : .notSupported
        }
    }

    public var isReady: Bool { self == .ready || self == .targetReady }

    /// The page's action: continue an existing device key, or start one.
    public static func actionTitle(_ server: ServerProfile) -> String {
        server.authMethod == .sshKey && (server.identityKeyId.map { DeviceKeyID($0) != nil } ?? false)
            ? "Continue device key setup" : "Set up device key"
    }

    public static func loginDescription(_ server: ServerProfile) -> String {
        let device = server.identityKeyId.map { DeviceKeyID($0) != nil } ?? false
        let login = server.authMethod == .sshKey && device ? "Device key login"
            : server.authMethod == .password ? "Password login" : "SSH key login"
        return server.jumpChain.isEmpty ? login : login + " via jump host"
    }
}
