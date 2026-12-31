import Foundation
import ShinL10n

@MainActor
public protocol DeviceKeyGate: AnyObject {
    func authenticate(reason: String) -> Bool
    func setAlwaysAsk(_ value: Bool, forKeyID keyID: String)
}

/// A gate that can wait for Face ID (NR-99b). The detail page prefers it: the switch is disabled while the prompt is
/// up, `setAlwaysAsk` runs only after a yes, and a no (or a cancelled prompt) puts the switch back.
@MainActor
public protocol AsyncDeviceKeyGate: DeviceKeyGate {
    func authenticateAsync(reason: String) async -> Bool
}

public struct DeviceKeyDetail: Sendable, Equatable {
    public let id: String
    public let name: String
    public let typeLabel: String
    public let fingerprint: String
    public let publicKeyLine: String
    public let installedOn: [String]
    public let isFaceIdProtected: Bool
    public let alwaysAsk: Bool
    public let privateKeyAvailable: Bool
    public let comment: String?
    public let importedDateText: String?

    public init(
        id: String,
        name: String,
        typeLabel: String,
        fingerprint: String,
        publicKeyLine: String,
        installedOn: [String],
        isFaceIdProtected: Bool,
        alwaysAsk: Bool,
        privateKeyAvailable: Bool,
        comment: String? = nil,
        importedDateText: String? = nil
    ) {
        self.id = id
        self.name = name
        self.typeLabel = typeLabel
        self.fingerprint = fingerprint
        self.publicKeyLine = publicKeyLine
        self.installedOn = installedOn
        self.isFaceIdProtected = isFaceIdProtected
        self.alwaysAsk = alwaysAsk
        self.privateKeyAvailable = privateKeyAvailable
        self.comment = comment
        self.importedDateText = importedDateText
    }

    public var needsReimport: Bool { !privateKeyAvailable }

    public var showsAlwaysAskSwitch: Bool { isFaceIdProtected && privateKeyAvailable }

    public var faceIdCaption: String? {
        faceIdCaption(deviceName: ServerDeviceCopy.currentDeviceName)
    }

    public func faceIdCaption(deviceName: String) -> String? {
        if needsReimport {
            return L10n.Server.keyFaceIdReimport
        }
        if isFaceIdProtected { return nil }
        return L10n.Server.keyNoFaceId(deviceName)
    }

    public var listRowSubtitle: String {
        if needsReimport { return L10n.Server.needsReimport }
        var parts: [String] = []
        if let comment, !comment.isEmpty { parts.append(comment) }
        if let importedDateText, !importedDateText.isEmpty { parts.append(L10n.Server.addedDate(importedDateText)) }
        return parts.isEmpty ? typeLabel : parts.joined(separator: "\n")
    }

    public var installedOnText: String {
        installedOn.isEmpty ? L10n.Server.notKnownOnDevice : installedOn.joined(separator: ", ")
    }

    public var copyText: String { publicKeyLine }

    public var shareText: String { publicKeyLine }

    public var wrappedFingerprint: String {
        HostKeyFingerprintText.wrapped(fingerprint)
    }
}
