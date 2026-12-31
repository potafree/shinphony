import Foundation
import ServerUI
import ShinAuth
import ShinL10n
import ShinModels
import ShinSSH

/// Settings ▸ Device keys (NR-56b pages): the saved keys as detail rows, and what a delete does.
public enum DeviceKeyRows {
    /// One row per saved key. A Secure Enclave key's public line comes from `publicKeys` (read without Face ID, M23);
    /// a missing line means the private key is gone ("Needs re-import"). NR-99b: `alwaysAsk` is the Face ID policy's
    /// per-key list (U5); `withoutFaceID` the keys created without Face ID (U6) — when it is known, it decides
    /// whether a device key shows the "Always ask" switch.
    public static func details(
        keys: [StoredSshKey], servers: [ServerProfile], publicKeys: [String: String],
        alwaysAsk: Set<String> = [], withoutFaceID: Set<String>? = nil,
        dateText: (Date) -> String = { date in
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyy-MM-dd"
            return formatter.string(from: date)
        }
    ) -> [DeviceKeyDetail] {
        keys.map { key in
            let device = DeviceKeyID(key.id) != nil
            let line = publicKeys[key.id]
            let installed = servers.filter { $0.identityKeyId == key.id || $0.jumpChain.contains { $0.identityKeyId == key.id } }
                .map(\.name)
            return DeviceKeyDetail(
                id: key.id, name: key.name, typeLabel: device ? "Secure Enclave (P-256)" : L10n.Wiring.importedKey,
                fingerprint: line.flatMap(fingerprint(ofPublicLine:)) ?? "",
                publicKeyLine: line ?? "", installedOn: installed,
                isFaceIdProtected: device
                    && (withoutFaceID.map { !$0.contains(key.id) } ?? (key.comment ?? "").contains("Face ID")),
                alwaysAsk: alwaysAsk.contains(key.id),
                privateKeyAvailable: device ? line != nil : true,
                comment: key.comment, importedDateText: dateText(key.createdAt))
        }
    }

    public static func fingerprint(ofPublicLine line: String) -> String? {
        let parts = line.split(separator: " ")
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else { return nil }
        return SSHHostKey(blob: blob).sha256Fingerprint
    }

    public enum DeleteRoute: Equatable, Sendable {
        /// An imported key: delete it and every reference (ComputerBook).
        case importedKey(String)
        /// A device key: removal revokes it on its computers first (the NR-99b stores, through the seam).
        case deviceKey(DeviceKeyRevokeRequest)
    }

    public static func deleteRoute(_ detail: DeviceKeyDetail, servers: [ServerProfile]) -> DeleteRoute {
        guard DeviceKeyID(detail.id) != nil else { return .importedKey(detail.id) }
        let host = servers.first { $0.identityKeyId == detail.id }?.id ?? ""
        return .deviceKey(DeviceKeyRevokeRequest(hostId: host, keyId: detail.id))
    }
}
