import Foundation
import ShinAuth
import ShinModels

/// One key the Hook manages on the computer (`keys list`).
public struct InstalledDeviceKey: Equatable, Sendable {
    public let id: String
    public let state: String
}

/// What installing a device key will change, shown before anything is written: the exact line, the file sshd reads
/// for this account (chosen by the Hook from sshd_config, M85), the computer and the user.
public struct DeviceKeyInstallPreview: Equatable, Sendable {
    public let keyID: DeviceKeyID
    public let fingerprint: String
    /// The exact line the Hook appends: `<public key> shinphony:<key id>`.
    public let addition: String
    /// The file the Hook reported, when it reports one; otherwise the account's sshd authorized keys file.
    public let file: String?
    public let host: String
    public let port: Int
    public let user: String
    /// The connection has a saved password, so the person must choose to keep it protected or remove it.
    public var savedPasswordChoiceRequired: Bool

    public var fileDescription: String {
        file ?? "the authorized_keys file sshd reads for \(user)"
    }
}

/// The person's answer to the preview. There is no default for the saved password.
public enum DeviceKeyInstallConsent: Equatable, Sendable {
    case cancel
    case install(SavedPasswordChoice?)
}

/// The device key side of the Hook's `keys` command. The Hook writes the file sshd actually reads (M85); this type
/// only runs `keys list | preview | install | revoke` through `HookCommandRunner` and checks the answers. `list` and
/// `preview` are the read-only precheck (M26).
public struct DeviceKeyInstaller: Sendable {
    public static let readOnlyCommands: [[String]] = [["keys", "list"], ["keys", "preview"]]

    private let runner: any HookCommandRunner

    public init(runner: any HookCommandRunner) {
        self.runner = runner
    }

    /// The capability probe: a Hook that cannot list keys cannot enrol one.
    public func precheck() async throws -> [InstalledDeviceKey] {
        let result = try await runner.run(["keys", "list"], input: nil)
        guard result.exitCode == 0, let object = Self.object(result.stdout), object["schema"] == .int(1),
              case let .array(keys)? = object["keys"]
        else { throw DeviceKeySetupError.hook(code: "hardware_key_helper_update_required") }
        return keys.compactMap { value in
            guard let row = value.objectValue, case let .string(id)? = row["id"] else { return nil }
            if case let .string(state)? = row["state"] { return InstalledDeviceKey(id: id, state: state) }
            return InstalledDeviceKey(id: id, state: "")
        }
    }

    public func preview(_ key: PublicDeviceKey, on target: ServerProfile) async throws -> DeviceKeyInstallPreview {
        let object = try await request("preview", key.id, publicKey: key.publicKey)
        guard case let .string(addition)? = object["addition"], addition == key.publicKey + " shinphony:" + key.id.rawValue,
              case let .string(fingerprint)? = object["fingerprint"]
        else { throw DeviceKeySetupError.hook(code: "keys_invalid_response") }
        var file: String?
        if case let .string(value)? = object["file"], !value.isEmpty { file = value }
        return DeviceKeyInstallPreview(keyID: key.id, fingerprint: fingerprint, addition: addition, file: file,
                                       host: target.host, port: target.port, user: target.username,
                                       savedPasswordChoiceRequired: false)
    }

    public func install(_ key: PublicDeviceKey) async throws {
        let object = try await request("install", key.id, publicKey: key.publicKey)
        guard object["state"] == .string("installed") else { throw DeviceKeySetupError.hook(code: "keys_install_not_verified") }
    }

    /// Removes this key's line from the file sshd reads (`keys revoke`, stdin `{"id"}`). A lost answer is safe to
    /// repeat: the Hook answers `revoked` for a key that is already gone.
    public func revoke(_ id: DeviceKeyID) async throws {
        let object = try await request("revoke", id, publicKey: nil)
        guard object["state"] == .string("revoked") else { throw DeviceKeySetupError.hook(code: "keys_revoke_not_verified") }
    }

    private func request(_ operation: String, _ id: DeviceKeyID, publicKey: String?) async throws -> [String: JSONValue] {
        var input: [String: JSONValue] = ["id": .string(id.rawValue)]
        if let publicKey { input["publicKey"] = .string(publicKey) }
        let result = try await runner.run(["keys", operation], input: PairJSON.encode(.object(input)))
        guard result.exitCode == 0 else {
            let word = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if word.range(of: "^keys_[a-z_]{1,80}$", options: .regularExpression) != nil {
                throw DeviceKeySetupError.hook(code: word)
            }
            if let object = Self.object(result.stdout), let code = HookErrorOutput.code(object), code.hasPrefix("keys_") {
                throw DeviceKeySetupError.hook(code: code)
            }
            throw DeviceKeySetupError.hook(code: "keys_operation_failed")
        }
        guard let object = Self.object(result.stdout), object["schema"] == .int(1), object["id"] == .string(id.rawValue) else {
            throw DeviceKeySetupError.hook(code: "keys_invalid_response")
        }
        return object
    }

    private static func object(_ text: String) -> [String: JSONValue]? {
        PairJSON.parse(text.trimmingCharacters(in: .whitespacesAndNewlines))?.objectValue
    }
}
