import CryptoKit
import Foundation
import LocalAuthentication
import Security

public enum HardwareSshKeyError: Error { case invalidInput, unavailable }

/// Why a stored key could not be handed out (#735): the step (`copy`: `SecItemCopyMatching`, `token`: the item is not
/// a Secure Enclave key) and the Security status. Never key material or an identifier.
public struct HardwareSshKeyLookupFailure: Error, Equatable {
  public let stage: String
  public let status: Int

  public init(stage: String, status: Int) {
    self.stage = stage
    self.status = status
  }
}

/// Why creating a key failed: the step and the Security status only, never key material (NR-99b r3).
public struct HardwareSshKeyCreateFailure: Error, CustomStringConvertible {
  public let stage: String
  public let domain: String
  public let status: Int

  public init(stage: String, domain: String, status: Int) {
    self.stage = stage
    self.domain = domain
    self.status = status
  }

  init(stage: String, _ error: Unmanaged<CFError>?) {
    let nsError = error.map { $0.takeRetainedValue() as Error as NSError }
    self.init(stage: stage, domain: nsError?.domain ?? "none", status: nsError?.code ?? 0)
  }

  public var description: String { "\(stage) \(domain) \(status)" }
}

/// Secure Enclave P-256 SSH keys in the Keychain. Private keys remain inside the Secure Enclave; callers receive an
/// identifier, an OpenSSH public key or a 64-byte ECDSA signature. Every call blocks on Security: run it off the main
/// thread.
public struct HardwareSshKeychain {
  public init() {}

  public static var isSupported: Bool {
    let auth = LAContext()
    var error: NSError?
    return SecureEnclave.isAvailable && auth.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
  }

  public static var isSecureEnclaveAvailable: Bool { SecureEnclave.isAvailable }

  public func query(id: String) -> [String: Any] {
    [kSecClass as String: kSecClassKey, kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
     kSecAttrApplicationTag as String: Data(("net.potafree.shinphony.ssh." + id).utf8)]
  }

  public func key(id: String, context: LAContext?) throws -> SecKey {
    var attributes = query(id: id)
    attributes[kSecReturnRef as String] = true
    if let context { attributes[kSecUseAuthenticationContext as String] = context }
    else {
      let silent = LAContext()
      silent.interactionNotAllowed = true
      attributes[kSecUseAuthenticationContext as String] = silent
    }
    var item: CFTypeRef?
    let status = SecItemCopyMatching(attributes as CFDictionary, &item)
    guard status == errSecSuccess, let item else {
      throw HardwareSshKeyLookupFailure(stage: "copy", status: Int(status))
    }
    let key = item as! SecKey
    guard let details = SecKeyCopyAttributes(key) as? [String: Any],
          details[kSecAttrTokenID as String] as? String == kSecAttrTokenIDSecureEnclave as String else {
      throw HardwareSshKeyLookupFailure(stage: "token", status: 0)
    }
    return key
  }

  /// The raw `r || s` signature (64 bytes).
  public func signature(id: String, data: Data, context: LAContext?) throws -> Data {
    try Self.rawSignature(key: try self.key(id: id, context: context), data: data)
  }

  public static func rawSignature(key: SecKey, data: Data) throws -> Data {
    var error: Unmanaged<CFError>?
    guard let signature = SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256,
        data as CFData, &error) as Data? else {
      if let error { throw error.takeRetainedValue() }
      throw HardwareSshKeyError.unavailable
    }
    let parsed = try P256.Signing.ECDSASignature(derRepresentation: signature)
    return parsed.rawRepresentation
  }

  public func openQuery(id: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "net.potafree.shinphony.hardware-ssh-open",
     kSecAttrAccount as String: id, kSecAttrSynchronizable as String: false]
  }

  public func opensWithoutBiometry(id: String) -> Bool {
    SecItemCopyMatching(openQuery(id: id) as CFDictionary, nil) == errSecSuccess
  }

  /// Device keys live in the Secure Enclave, on this device only, and only while a passcode is set.
  public static let keyAccessibility = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly

  /// The access-control flags of a new key: `.biometryCurrentSet` only when the person asked for Face ID (#723).
  public static func accessFlags(biometry: Bool) -> SecAccessControlCreateFlags {
    biometry ? [.privateKeyUsage, .biometryCurrentSet] : [.privateKeyUsage]
  }

  public func create(id: String, context: LAContext, biometry: Bool) throws -> String {
    // A stable pending id makes retry safe. Never replace an existing key.
    let cached = try cachedPublicKey(id: id)
    if let existing = try? key(id: id, context: context) {
      let value = try Self.publicKey(existing)
      if let cached, cached != value { throw HardwareSshKeyError.unavailable }
      try cachePublicKey(id: id, value: value)
      return value
    }
    // Invalidation by a biometric change is not permission to generate a
    // different key under the same durable enrollment reference.
    guard cached == nil else { throw HardwareSshKeyError.unavailable }
    var error: Unmanaged<CFError>?
    guard let access = SecAccessControlCreateWithFlags(nil, Self.keyAccessibility,
        Self.accessFlags(biometry: biometry), &error) else {
      throw HardwareSshKeyCreateFailure(stage: "access_control", error)
    }
    let attributes: [String: Any] = [
      kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
      kSecAttrKeySizeInBits as String: 256,
      kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
      kSecUseAuthenticationContext as String: context,
      kSecPrivateKeyAttrs as String: [
        kSecAttrIsPermanent as String: true,
        kSecAttrApplicationTag as String: Data(("net.potafree.shinphony.ssh." + id).utf8),
        kSecAttrAccessControl as String: access,
      ],
    ]
    if !biometry {
      var marker = openQuery(id: id)
      marker[kSecAttrAccessible as String] = Self.keyAccessibility
      marker[kSecValueData as String] = Data("1".utf8)
      let status = SecItemAdd(marker as CFDictionary, nil)
      guard status == errSecSuccess || status == errSecDuplicateItem else {
        throw HardwareSshKeyCreateFailure(stage: "open_marker", domain: NSOSStatusErrorDomain, status: Int(status))
      }
    }
    guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, &error) else {
      if !biometry { SecItemDelete(openQuery(id: id) as CFDictionary) }
      throw HardwareSshKeyCreateFailure(stage: "generate", error)
    }
    let value = try Self.publicKey(key)
    try cachePublicKey(id: id, value: value)
    return value
  }

  /// Removes the private key, the public record and the no-biometry marker. True when nothing is left.
  public func delete(id: String) -> Bool {
    let status = SecItemDelete(query(id: id) as CFDictionary)
    let publicStatus = SecItemDelete(publicQuery(id: id) as CFDictionary)
    SecItemDelete(openQuery(id: id) as CFDictionary)
    return (status == errSecSuccess || status == errSecItemNotFound) &&
      (publicStatus == errSecSuccess || publicStatus == errSecItemNotFound)
  }

  public func publicQuery(id: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "net.potafree.shinphony.hardware-ssh-public",
     kSecAttrAccount as String: id, kSecAttrSynchronizable as String: false]
  }

  /// Public material only: never touches the biometric-gated private key (M23).
  public func cachedPublicKey(id: String) throws -> String? {
    var query = publicQuery(id: id)
    query[kSecReturnData as String] = true
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item as? Data, data.count <= 1024,
          let value = String(data: data, encoding: .utf8) else { throw HardwareSshKeyError.unavailable }
    return value
  }

  public func cachePublicKey(id: String, value: String) throws {
    if let cached = try cachedPublicKey(id: id) {
      guard cached == value else { throw HardwareSshKeyError.unavailable }
      return
    }
    var attributes = publicQuery(id: id)
    attributes[kSecValueData as String] = Data(value.utf8)
    attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else { throw HardwareSshKeyError.unavailable }
  }

  /// The OpenSSH public key line of a P-256 key.
  public static func publicKey(_ key: SecKey) throws -> String {
    guard let publicKey = SecKeyCopyPublicKey(key),
          let point = SecKeyCopyExternalRepresentation(publicKey, nil) as Data?,
          point.count == 65, point.first == 4 else { throw HardwareSshKeyError.unavailable }
    func string(_ data: Data) -> Data {
      var size = UInt32(data.count).bigEndian
      var result = withUnsafeBytes(of: &size) { Data($0) }
      result.append(data)
      return result
    }
    let blob = string(Data("ecdsa-sha2-nistp256".utf8)) + string(Data("nistp256".utf8)) + string(point)
    return "ecdsa-sha2-nistp256 " + blob.base64EncodedString()
  }
}
