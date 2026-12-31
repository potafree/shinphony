import CryptoKit
import Foundation
import Security

/// Code shared by the app, the Notification Service Extension and the Live
/// Activity widget. Everything shared between the three targets lives in one
/// Keychain access group: the per-pairing private key, the hostRef map and the
/// notification preview level. No plaintext is persisted and nothing here logs
/// notification content.
public enum PrivateNotificationShared {
  /// One X25519 key per notification pairing; the account is the host id.
  public static let keychainService = "shinphony.notify.e2e"
  /// Phone-local metadata (hostRef map, preview level) in the same shared
  /// access group, so no App Group or portal setup is needed.
  public static let metaService = "shinphony.notify.meta"
  public static let previewAccount = "preview"
  public static let hostRefAccountPrefix = "hostref."
  /// Fixed HKDF info shared with the Hook. Do not change it without a version
  /// bump on both sides.
  public static let hkdfInfo = Data("shinphony-notify-v1".utf8)
  public static let aadPrefix = Data("shinphony-notify-v1".utf8)
  private static func isASCIIAlnum(_ scalar: UnicodeScalar) -> Bool {
    (scalar.value >= 0x30 && scalar.value <= 0x39)
      || (scalar.value >= 0x41 && scalar.value <= 0x5A)
      || (scalar.value >= 0x61 && scalar.value <= 0x7A)
  }

  /// Validates `<10-char-alnum-TeamID>.<reverse-DNS-bundle-id>.shared` from Info.plist's
  /// `ShinphonyKeychainAccessGroup` so custom fork bundle IDs configured via `Local.xcconfig`
  /// share one Keychain access group across the main app and extensions.
  public static func resolvedKeychainAccessGroup(info: [String: Any]) -> String? {
    guard let value = info["ShinphonyKeychainAccessGroup"] as? String,
          !value.contains("$("),
          value.hasSuffix(".shared") else {
      return nil
    }
    let prefix = String(value.dropLast(".shared".count))
    guard let firstDot = prefix.firstIndex(of: ".") else { return nil }
    let teamID = String(prefix[..<firstDot])
    let bundleID = String(prefix[prefix.index(after: firstDot)...])
    guard teamID.count == 10, teamID.unicodeScalars.allSatisfy(isASCIIAlnum) else {
      return nil
    }
    let labels = bundleID.split(separator: ".", omittingEmptySubsequences: false)
    guard labels.count >= 2,
          labels.allSatisfy({ label in
            guard !label.isEmpty,
                  let first = label.unicodeScalars.first,
                  let last = label.unicodeScalars.last,
                  isASCIIAlnum(first), isASCIIAlnum(last) else { return false }
            return label.unicodeScalars.allSatisfy { isASCIIAlnum($0) || $0 == "-" }
          }) else {
      return nil
    }
    return value
  }

  /// `$(AppIdentifierPrefix)$(SHIN_SHARED_KEYCHAIN_GROUP)` at signing time.
  /// Info.plist provides the team-prefixed shared group for both official and
  /// custom-fork bundle IDs; the fallback keeps simulator builds working when
  /// the prefix is unstamped.
  public static var keychainAccessGroup: String? {
    if let resolved = resolvedKeychainAccessGroup(info: Bundle.main.infoDictionary ?? [:]) {
      return resolved
    }
    return "DKSW9646HG.net.potafree.shinphony.shared"
  }

  public struct Host: Codable, Equatable {
    public var hostId: String
    public var name: String

    public init(hostId: String, name: String) {
      self.hostId = hostId
      self.name = name
    }
  }

  // MARK: - Keychain primitives (shared access group)

  private static func query(service: String, account: String) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    if let group = keychainAccessGroup { query[kSecAttrAccessGroup as String] = group }
    return query
  }

  /// A Keychain read keeps "no such item" and "the keychain refused" apart: an unreadable preview level falls
  /// back to the strictest level, and an unreadable key is never replaced (the pairing would break).
  public enum KeychainRead {
    case absent
    case failed(OSStatus)
    case data(Data)
  }

  /// The Keychain calls this file makes, one seam so a host test can force a status. The app, the Notification
  /// Service Extension and the widget use `.system`; nothing else writes these items.
  public struct KeychainAccess {
    public var read: ([String: Any]) -> KeychainRead
    public var add: ([String: Any]) -> OSStatus
    public var update: ([String: Any], [String: Any]) -> OSStatus
    public var delete: ([String: Any]) -> OSStatus

    public static let system = KeychainAccess(
      read: { query in
        var item = query
        item[kSecReturnData as String] = true
        item[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: CFTypeRef?
        let status = SecItemCopyMatching(item as CFDictionary, &found)
        if status == errSecItemNotFound { return .absent }
        guard status == errSecSuccess else { return .failed(status) }
        guard let data = found as? Data else { return .failed(errSecDecode) }
        return .data(data)
      },
      add: { SecItemAdd($0 as CFDictionary, nil) },
      update: { SecItemUpdate($0 as CFDictionary, $1 as CFDictionary) },
      delete: { SecItemDelete($0 as CFDictionary) })
  }

  static var keychain = KeychainAccess.system

  static func read(service: String, account: String) -> KeychainRead {
    keychain.read(query(service: service, account: account))
  }

  @discardableResult
  static func write(_ data: Data, service: String, account: String) -> Bool {
    // Replace in place: an update keeps the item (and its accessibility), and an add happens only when the
    // account does not exist. Deleting first loses the item whenever the add is refused.
    let status = keychain.update(query(service: service, account: account),
                                 [kSecValueData as String: data])
    if status == errSecSuccess { return true }
    guard status == errSecItemNotFound else { return false }
    var add = query(service: service, account: account)
    add[kSecValueData as String] = data
    // The NSE and the widget run while the phone is locked; the weakest class
    // that still works there, and the item stays on this device.
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    return keychain.add(add) == errSecSuccess
  }

  @discardableResult
  static func delete(service: String, account: String) -> Bool {
    let status = keychain.delete(query(service: service, account: account))
    return status == errSecSuccess || status == errSecItemNotFound
  }

  private static func meta(_ account: String) -> [String: Any]? {
    guard case let .data(data) = read(service: metaService, account: account),
          let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      return nil
    }
    return object
  }

  // MARK: - hostRef map

  private static func hostAccount(_ hostRef: String) -> String? {
    guard hostRef.range(of: "^[A-Za-z0-9_-]{22}$", options: .regularExpression) != nil else {
      return nil
    }
    return hostRefAccountPrefix + hostRef
  }

  /// Every hostRef -> {hostId, name} item in the shared group.
  public static func hosts() -> [String: Host] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: metaService,
      kSecReturnAttributes as String: true,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitAll,
    ]
    if let group = keychainAccessGroup { query[kSecAttrAccessGroup as String] = group }
    var found: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess,
          let items = found as? [[String: Any]] else { return [:] }
    var map: [String: Host] = [:]
    for item in items {
      guard let account = item[kSecAttrAccount as String] as? String,
            account.hasPrefix(hostRefAccountPrefix),
            let data = item[kSecValueData as String] as? Data,
            let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let hostId = raw["hostId"] as? String, identifier(hostId) else { continue }
      let ref = String(account.dropFirst(hostRefAccountPrefix.count))
      map[ref] = Host(hostId: hostId, name: raw["name"] as? String ?? "")
    }
    return map
  }

  public static func host(_ hostRef: String?) -> Host? {
    guard let hostRef, let account = hostAccount(hostRef), let raw = meta(account),
          let hostId = raw["hostId"] as? String, identifier(hostId) else { return nil }
    return Host(hostId: hostId, name: raw["name"] as? String ?? "")
  }

  /// Name for a Live Activity or notification, or nil when the phone has no
  /// map entry (never a guess from relay data).
  public static func hostName(_ hostRef: String?) -> String? {
    guard let host = host(hostRef) else { return nil }
    let name = host.name.trimmingCharacters(in: .whitespacesAndNewlines)
    return name.isEmpty ? nil : name
  }

  @discardableResult
  public static func setHost(hostRef: String, hostId: String, name: String) -> Bool {
    guard identifier(hostId), let account = hostAccount(hostRef),
          let data = try? JSONSerialization.data(withJSONObject: [
            "hostId": hostId,
            "name": String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64)),
          ]) else { return false }
    return write(data, service: metaService, account: account)
  }

  public static func removeHost(hostId: String) {
    guard identifier(hostId) else { return }
    for (ref, host) in hosts() where host.hostId == hostId {
      delete(service: metaService, account: hostRefAccountPrefix + ref)
    }
  }

  public static func identifier(_ value: String) -> Bool {
    value.range(of: "^[A-Za-z0-9_-]{1,64}$", options: .regularExpression) != nil
  }

  // MARK: - Notification preview level

  /// "full" (unset), "title" or "none"; read by the NSE on the phone only. A keychain that cannot be read, or a
  /// record that does not parse, is "none": without the user's stored choice nothing is shown.
  public static func preview() -> String {
    switch read(service: metaService, account: previewAccount) {
    case .absent:
      return "full"
    case .failed:
      return "none"
    case let .data(data):
      guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let value = raw["level"] as? String,
            ["full", "title", "none"].contains(value) else {
        return "none"
      }
      return value
    }
  }

  @discardableResult
  public static func setPreview(_ value: String) -> Bool {
    guard ["full", "title", "none"].contains(value),
          let data = try? JSONSerialization.data(withJSONObject: ["level": value]) else {
      return false
    }
    return write(data, service: metaService, account: previewAccount)
  }

  // MARK: - Per-pairing private key

  private static func keyQuery(hostId: String) -> [String: Any] {
    query(service: keychainService, account: hostId)
  }

  /// Raw X25519 private key for this host, when one was created.
  public static func privateKey(hostId: String) -> Data? {
    guard identifier(hostId) else { return nil }
    guard case let .data(raw) = read(service: keychainService, account: hostId), raw.count == 32 else {
      return nil
    }
    return raw
  }

  public static func publicKey(hostId: String) -> Data? {
    guard let raw = privateKey(hostId: hostId),
          let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw) else { return nil }
    return key.publicKey.rawRepresentation
  }

  /// The key of this host, created only when the account is absent: a keychain that cannot be read must not
  /// replace the key (that would invalidate every pairing made with its public half) and reports nil instead.
  public static func ensureKey(hostId: String) -> Data? {
    guard identifier(hostId) else { return nil }
    switch read(service: keychainService, account: hostId) {
    case .failed:
      return nil
    case let .data(raw):
      guard raw.count == 32,
            let key = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw) else {
        return nil
      }
      return key.publicKey.rawRepresentation
    case .absent:
      let key = Curve25519.KeyAgreement.PrivateKey()
      var add = keyQuery(hostId: hostId)
      add[kSecValueData as String] = key.rawRepresentation
      add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      guard keychain.add(add) == errSecSuccess else { return nil }
      return key.publicKey.rawRepresentation
    }
  }

  @discardableResult
  public static func deleteKey(hostId: String) -> Bool {
    guard identifier(hostId) else { return false }
    return delete(service: keychainService, account: hostId)
  }

  // MARK: - Envelope

  public struct Opened {
    public let title: String
    public let body: String
    public let hostRef: String
    /// The task's terminal route from the sealed plaintext, as JSON text. The
    /// Notification Service Extension hands it to the app as `contextJSON`;
    /// the alert itself never shows it.
    public var route: String? = nil
    /// The sealed category and agent session ([e2eFacts]), kept in
    /// `userInfo["e2eFacts"]` so the app can match the delivered notification
    /// to its session later (state invariants B10).
    public var facts: [String: String]? = nil

    public init(title: String, body: String, hostRef: String, route: String? = nil, facts: [String: String]? = nil) {
      self.title = title
      self.body = body
      self.hostRef = hostRef
      self.route = route
      self.facts = facts
    }
  }

  /// Opens the relay envelope for this phone. Returns nil on any failure so
  /// the caller keeps the generic alert instead of a partial plaintext.
  public static func open(_ envelope: [String: Any], hostRef: String) -> [String: Any]? {
    guard let host = host(hostRef), let raw = privateKey(hostId: host.hostId) else { return nil }
    return openEnvelope(envelope, privateKey: raw, aad: aadPrefix + Data(hostRef.utf8))
  }

  /// Opens an envelope with an explicit private key and associated data. Split
  /// out so the route envelope has a host-side vector check without a
  /// Keychain, and so the AAD stays explicit at every call site.
  public static func openEnvelope(_ envelope: [String: Any], privateKey raw: Data, aad: Data) -> [String: Any]? {
    guard raw.count == 32,
          let phone = try? Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw),
          let epkText = envelope["epk"] as? String,
          let epk = decodeBase64URL(epkText), epk.count == 32,
          let ephPublic = try? Curve25519.KeyAgreement.PublicKey(rawRepresentation: epk),
          let nonceText = (envelope["n"] as? String) ?? (envelope["nonce"] as? String),
          let nonce = decodeBase64URL(nonceText), nonce.count == 12,
          let ctText = envelope["ct"] as? String,
          let sealed = decodeBase64URL(ctText), sealed.count >= 16,
          let shared = try? phone.sharedSecretFromKeyAgreement(with: ephPublic) else { return nil }
    let salt = epk + phone.publicKey.rawRepresentation
    let key = HKDF<SHA256>.deriveKey(
      inputKeyMaterial: SymmetricKey(data: shared),
      salt: salt,
      info: hkdfInfo,
      outputByteCount: 32)
    guard let box = try? ChaChaPoly.SealedBox(
            nonce: ChaChaPoly.Nonce(data: nonce),
            ciphertext: sealed.prefix(sealed.count - 16),
            tag: sealed.suffix(16)),
          let plain = try? ChaChaPoly.open(box, using: key, authenticating: aad),
          let object = try? JSONSerialization.jsonObject(with: plain) as? [String: Any] else { return nil }
    return object
  }

  /// Opens a private Live Activity route with this host's key. The Hook seals
  /// it with the hostRef as associated data; a host that seals without one is
  /// still readable, and in both cases the phone's key gates the contents.
  public static func openRoute(_ envelope: [String: Any], hostId: String, hostRef: String?) -> [String: Any]? {
    guard identifier(hostId),
          (envelope["v"] as? Int) == 1 || (envelope["v"] as? NSNumber)?.intValue == 1,
          let raw = privateKey(hostId: hostId) else { return nil }
    for scope in [hostRef, hostId].compactMap({ $0 }) {
      if let opened = openEnvelope(envelope, privateKey: raw, aad: aadPrefix + Data(scope.utf8)) {
        return opened
      }
    }
    return nil
  }

  // MARK: - Delivered notification facts (state invariants B10)

  /// The sealed plaintext's category and agent session, bounded, for the
  /// Notification Service Extension to keep in `userInfo["e2eFacts"]` so the
  /// app can later tell which session a delivered private notification was
  /// about. Each key is present only when valid; nil when neither is.
  public static func e2eFacts(_ opened: [String: Any]) -> [String: String]? {
    var facts: [String: String] = [:]
    if let category = opened["category"] as? String, factCategory(category) { facts["category"] = category }
    if let session = opened["session"] as? String, factSession(session) { facts["session"] = session }
    return facts.isEmpty ? nil : facts
  }

  /// The routing facts of one Shinphony notification, read from its
  /// `userInfo`. Raw, bounded fields only: the app derives the session
  /// key and makes every decision. Nil when it is not a well-formed
  /// Shinphony notification (no `shinphony` dict with host, event, status).
  public static func deliveredFacts(_ userInfo: [AnyHashable: Any]) -> [String: Any]? {
    guard let payload = userInfo["shinphony"] as? [String: Any],
          let host = payload["hostId"] as? String, identifier(host),
          let event = payload["eventId"] as? String, identifier(event),
          let status = payload["status"] as? String,
          ["completed", "failed", "attention"].contains(status) else { return nil }
    var facts: [String: Any] = ["hostId": host, "eventId": event, "status": status]
    // Category and session: plaintext details or the NSE's stamp. First
    // valid wins.
    var sources: [[String: Any]] = []
    if let details = payload["details"] as? [String: Any] { sources.append(details) }
    if let stamped = userInfo["e2eFacts"] as? [String: Any] { sources.append(stamped) }
    for source in sources {
      if facts["category"] == nil, let value = source["category"] as? String, factCategory(value) {
        facts["category"] = value
      }
      if facts["session"] == nil, let value = source["session"] as? String, factSession(value) {
        facts["session"] = value
      }
    }
    // Agent and raw thread from the route: plaintext `context`, the NSE's
    // opened `contextJSON`.
    var routes: [[String: Any]] = []
    if let context = payload["context"] as? [String: Any] { routes.append(context) }
    if let text = userInfo["contextJSON"] as? String, text.utf8.count <= 1200,
       let data = text.data(using: .utf8),
       let route = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { routes.append(route) }
    for route in routes {
      guard let agent = route["agent"] as? String, let thread = route["thread"] as? String,
            !agent.isEmpty, agent.utf8.count <= 32, !thread.isEmpty, thread.utf8.count <= 400 else { continue }
      facts["agent"] = agent
      facts["thread"] = thread
      break
    }
    return facts
  }

  public static func factCategory(_ value: String) -> Bool {
    value.range(of: "^[a-z_]{1,32}$", options: .regularExpression) != nil
  }

  public static func factSession(_ value: String) -> Bool {
    value.range(of: "^[a-f0-9]{32}$", options: .regularExpression) != nil
  }

  public static func base64URL(_ data: Data) -> String {
    data.base64EncodedString()
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
      .replacingOccurrences(of: "=", with: "")
  }

  public static func decodeBase64URL(_ text: String) -> Data? {
    guard text.count <= 4096 else { return nil }
    var normalized = text
      .replacingOccurrences(of: "-", with: "+")
      .replacingOccurrences(of: "_", with: "/")
    let padding = (4 - normalized.count % 4) % 4
    if padding > 0 { normalized += String(repeating: "=", count: padding) }
    return Data(base64Encoded: normalized)
  }
}