import CryptoKit
import Foundation

// Engine C UDP media v1 cryptography, client side (#939, PR-A2). Byte-for-byte
// the C++20 reference in potafree/shinphony (hook/native/screen-host-core)
// native/screen-host-core/include/screen_host/udp_crypto.h (PR-H2), checked
// against its golden vectors (Tests/.../Fixtures/udp_media_v1.json).

/// HKDF-SHA256(ikm = udp_master_secret, salt = session_id as 8 big-endian
/// bytes), expanded once per label:
///   c2h      "shinphony-udp-v1-c2h"     32  client -> host AEAD key
///   h2c      "shinphony-udp-v1-h2c"     32  host -> client AEAD key
///   saltC2h  "shinphony-udp-v1-iv-c2h"   4  nonce prefix, client -> host
///   saltH2c  "shinphony-udp-v1-iv-h2c"   4  nonce prefix, host -> client
///   token    "shinphony-udp-v1-cookie"  32  host only: path tokens
/// Keys live in CryptoKit `SymmetricKey`s, whose storage CryptoKit zeroes when
/// freed; `wipe()` drops them and zeroes the salts at once.
public struct ScreenUDPSessionKeys {
  public private(set) var c2h: SymmetricKey
  public private(set) var h2c: SymmetricKey
  public private(set) var saltC2h: [UInt8]
  public private(set) var saltH2c: [UInt8]
  public private(set) var token: SymmetricKey
  public private(set) var isWiped = false

  public init<S: Collection>(masterSecret: S, sessionId: UInt64) where S.Element == UInt8 {
    let ikm = SymmetricKey(data: Array(masterSecret))
    var salt = [UInt8](repeating: 0, count: 8)
    for i in 0..<8 { salt[i] = UInt8(truncatingIfNeeded: sessionId >> (56 - 8 * UInt64(i))) }
    func expand(_ label: String, _ count: Int) -> SymmetricKey {
      HKDF<SHA256>.deriveKey(inputKeyMaterial: ikm, salt: salt, info: Data(label.utf8), outputByteCount: count)
    }
    c2h = expand("shinphony-udp-v1-c2h", 32)
    h2c = expand("shinphony-udp-v1-h2c", 32)
    saltC2h = expand("shinphony-udp-v1-iv-c2h", 4).withUnsafeBytes { Array($0) }
    saltH2c = expand("shinphony-udp-v1-iv-h2c", 4).withUnsafeBytes { Array($0) }
    token = expand("shinphony-udp-v1-cookie", 32)
  }

  /// Replaces every key with zeros (the old key storage is zeroed by CryptoKit
  /// when released) and zeroes the salts.
  public mutating func wipe() {
    let zero = SymmetricKey(data: [UInt8](repeating: 0, count: 32))
    c2h = zero; h2c = zero; token = zero
    for i in saltC2h.indices { saltC2h[i] = 0 }
    for i in saltH2c.indices { saltH2c[i] = 0 }
    isWiped = true
  }
}

public enum ScreenUDPCrypto {
  public static let keySize = 32
  public static let nonceSize = 12
  public static let tagSize = 16

  /// Nonce96 = salt (4 bytes) || packetSeq (8 bytes, big-endian).
  public static func nonce(salt: [UInt8], seq: UInt64) -> [UInt8] {
    var n = [UInt8](repeating: 0, count: nonceSize)
    for i in 0..<min(4, salt.count) { n[i] = salt[i] }
    for i in 0..<8 { n[4 + i] = UInt8(truncatingIfNeeded: seq >> (56 - 8 * UInt64(i))) }
    return n
  }

  /// Trunc32(HMAC-SHA256(K_token, src_ip || src_port_be16 || probe_nonce_be64)),
  /// the first four MAC bytes read big-endian; ip is 4 (IPv4) or 16 (IPv6) bytes.
  public static func pathToken(tokenKey: SymmetricKey, ip: [UInt8], port: UInt16, probeNonce: UInt64) -> UInt32 {
    var msg = Array(ip.prefix(16))
    msg.append(UInt8(port >> 8)); msg.append(UInt8(truncatingIfNeeded: port))
    for i in 0..<8 { msg.append(UInt8(truncatingIfNeeded: probeNonce >> (56 - 8 * UInt64(i)))) }
    let mac = HMAC<SHA256>.authenticationCode(for: msg, using: tokenKey)
    return mac.withUnsafeBytes { b in UInt32(b[0]) << 24 | UInt32(b[1]) << 16 | UInt32(b[2]) << 8 | UInt32(b[3]) }
  }

  /// RFC 8439 AEAD seal: ciphertext followed by the 16-byte tag.
  static func seal(key: SymmetricKey, nonce: [UInt8], aad: [UInt8], plaintext: [UInt8]) -> [UInt8]? {
    guard let n = try? ChaChaPoly.Nonce(data: nonce),
          let box = try? ChaChaPoly.seal(plaintext, using: key, nonce: n, authenticating: aad) else { return nil }
    var out = [UInt8](box.ciphertext)
    out.append(contentsOf: box.tag)
    return out
  }

  /// RFC 8439 AEAD open of ciphertext || tag; nil on a bad tag.
  static func open(key: SymmetricKey, nonce: [UInt8], aad: [UInt8], sealed: ArraySlice<UInt8>) -> [UInt8]? {
    guard sealed.count >= tagSize, let n = try? ChaChaPoly.Nonce(data: nonce) else { return nil }
    let split = sealed.endIndex - tagSize
    guard let box = try? ChaChaPoly.SealedBox(nonce: n, ciphertext: sealed[sealed.startIndex..<split],
                                              tag: sealed[split...]),
          let plain = try? ChaChaPoly.open(box, using: key, authenticating: aad) else { return nil }
    return [UInt8](plain)
  }
}

/// The last 128 packet sequence numbers at or below the highest one seen
/// (RFC 6479 style, two words + the maximum). Sequence 0 is never valid.
/// `check` is pure; call `accept` only after the packet's tag verified, so
/// forged packets never move the window.
public struct ScreenUDPReplayWindow: Sendable {
  public static let size: UInt64 = 128
  /// Bit i of (bits1:bits0) set: highest - i was seen.
  private var bits0: UInt64 = 0, bits1: UInt64 = 0
  public private(set) var highest: UInt64 = 0

  public init() {}

  public func check(_ seq: UInt64) -> Bool {
    if seq == 0 { return false }
    if seq > highest { return true }
    let age = highest - seq
    if age >= Self.size { return false }
    let word = age < 64 ? bits0 : bits1
    return (word >> (age & 63)) & 1 == 0
  }

  public mutating func accept(_ seq: UInt64) {
    guard check(seq) else { return }
    if seq > highest {
      let shift = seq - highest
      if shift >= Self.size {
        bits0 = 0; bits1 = 0
      } else if shift >= 64 {
        bits1 = bits0 << (shift - 64)
        bits0 = 0
      } else {
        bits1 = (bits1 << shift) | (bits0 >> (64 - shift))
        bits0 <<= shift
      }
      bits0 |= 1
      highest = seq
      return
    }
    let age = highest - seq
    if age < 64 { bits0 |= 1 << age } else { bits1 |= 1 << (age - 64) }
  }
}
