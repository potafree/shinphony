// Cross-language check for the private notification envelope.
//
// Run on macOS (CryptoKit is part of the OS):
//   swift native-ios/Extensions/NotificationService/Tests/vectors.swift
//
// It opens the Hook's `testdata/e2e_vectors.json` when that file exists and
// otherwise falls back to the fixed vector below. Both are opened with the
// same code the Notification Service Extension uses; a failure is a hard
// failure. The ciphertext below was produced by the Go side of the spec
// (X25519 + HKDF-SHA256 + ChaCha20-Poly1305), not by this file.
//
// Vector JSON keys read (aliases accepted): v, hostRef/host_ref, phonePrivate/
// phone_priv/phonePrivateKey, epk/ephemeralPublic/ephemeral_public, nonce/n,
// ct/ciphertext, plaintext/plaintextJSON/pt. Keys are base64url without padding.

import CryptoKit
import Foundation

struct Vector {
  let hostRef: String
  let phonePrivate: Data
  let epk: Data
  let nonce: Data
  let sealed: Data
  let plaintext: String
}

struct CheckFailure: Error, CustomStringConvertible {
  let description: String
}

func base64URL(_ text: String) -> Data? {
  var value = text.replacingOccurrences(of: "-", with: "+")
    .replacingOccurrences(of: "_", with: "/")
  let padding = (4 - value.count % 4) % 4
  if padding > 0 { value += String(repeating: "=", count: padding) }
  return Data(base64Encoded: value)
}

func field(_ object: [String: Any], _ names: [String]) -> Any? {
  for name in names where object[name] != nil { return object[name] }
  return nil
}

func string(_ object: [String: Any], _ names: [String]) throws -> String {
  guard let value = field(object, names) as? String, !value.isEmpty else {
    throw CheckFailure(description: "missing field \(names.joined(separator: "/"))")
  }
  return value
}

func data(_ object: [String: Any], _ names: [String]) throws -> Data {
  let text = try string(object, names)
  guard let value = base64URL(text) else {
    throw CheckFailure(description: "invalid base64url in \(names.joined(separator: "/"))")
  }
  return value
}

func read(_ object: [String: Any]) throws -> Vector {
  let hostRef = try string(object, ["hostRef", "host_ref"])
  let envelope = (field(object, ["envelope", "e2e"]) as? [String: Any]) ?? object
  return Vector(
    hostRef: hostRef,
    phonePrivate: try data(object, ["phonePrivate", "phone_priv", "phonePrivateKey"]),
    epk: try data(envelope, ["epk", "ephemeralPublic", "ephemeral_public", "ephemeralPublicKey"]),
    nonce: try data(envelope, ["n", "nonce"]),
    sealed: try data(envelope, ["ct", "ciphertext"]),
    plaintext: try string(object, ["plaintext", "plaintextJSON", "pt"]))
}

func open(_ vector: Vector) throws -> String {
  guard vector.phonePrivate.count == 32, vector.epk.count == 32,
        vector.nonce.count == 12, vector.sealed.count >= 16 else {
    throw CheckFailure(description: "unexpected field sizes")
  }
  let phone = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: vector.phonePrivate)
  let eph = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: vector.epk)
  let shared = try phone.sharedSecretFromKeyAgreement(with: eph)
  let key = HKDF<SHA256>.deriveKey(
    inputKeyMaterial: SymmetricKey(data: shared),
    salt: vector.epk + phone.publicKey.rawRepresentation,
    info: Data("shinphony-notify-v1".utf8),
    outputByteCount: 32)
  let box = try ChaChaPoly.SealedBox(
    nonce: ChaChaPoly.Nonce(data: vector.nonce),
    ciphertext: vector.sealed.prefix(vector.sealed.count - 16),
    tag: vector.sealed.suffix(16))
  let aad = Data("shinphony-notify-v1".utf8) + Data(vector.hostRef.utf8)
  let plain = try ChaChaPoly.open(box, using: key, authenticating: aad)
  guard let text = String(data: plain, encoding: .utf8) else {
    throw CheckFailure(description: "plaintext is not UTF-8")
  }
  return text
}

// Fixed vector: phone key 0x01..0x20, ephemeral key 0xa0..0xbf, nonce 0x30..0x3b.
let embedded: [String: Any] = [
  "v": 1,
  "hostRef": "A5MFjVveSmFFyXjgEwCOLa",
  "phonePrivate": "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA",
  "envelope": [
    "v": 1,
    "epk": "YFpyXSpK3-6xop4X7dYhwbdZPujNvESsbEq24vgF0jw",
    "n": "MDEyMzQ1Njc4OTo7",
    "ct":
      "nJ4rHJGHMCXkUnTmYKvjoC_G7L8WvTS2v1Iq7nhHhaXN0C1Q7sy_qyYa0tUN95rE2XWRYpU6MYUbclcZgzKY5ekvlFNPprOGYJrLEmg6uA6Dea23GCAkyAiFFgvbqhuZ8M8JzVMACF2-Xudtksvt2VZ7NT8v22xvalIlfAZLUqtcNCGfmz34G70UTXjKbK-BbgG20zbgD_fUbgeOV6awZr7RoM1AXC3vq50WbPyF8jI2HYBCoLDIVSKF51HT",
  ],
  "plaintext":
    "{\"category\":\"task_complete\",\"agent\":\"codex\",\"session\":\"fieldnotes\",\"title\":\"Deploy finished ✓\",\"body\":\"All 26 tests passed.\",\"project\":\"fieldnotes\",\"visibility\":\"private\"}",
]

let environment = ProcessInfo.processInfo.environment
let candidates = [
  environment["SHINPHONY_E2E_VECTORS"],
].compactMap { $0 }

var didFail = false
func check(_ name: String, _ body: () throws -> Void) {
  do {
    try body()
    print("ok \(name)")
  } catch {
    didFail = true
    print("FAIL \(name): \(error)")
  }
}

for path in candidates where FileManager.default.fileExists(atPath: path) {
  check("hook vectors \(path)") {
    let raw = try Data(contentsOf: URL(fileURLWithPath: path))
    guard let object = try JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
      throw CheckFailure(description: "not a JSON object")
    }
    let vector = try read(object)
    let opened = try open(vector)
    guard opened == vector.plaintext else {
      throw CheckFailure(description: "opened plaintext differs from the vector")
    }
  }
}

check("embedded vector") {
  let vector = try read(embedded)
  let opened = try open(vector)
  guard opened == vector.plaintext else {
    throw CheckFailure(description: "opened plaintext differs from the vector")
  }
  // Negative check: the AAD is bound to hostRef.
  var tampered = vector
  tampered = Vector(hostRef: "AAAAAAAAAAAAAAAAAAAAAA", phonePrivate: vector.phonePrivate,
                    epk: vector.epk, nonce: vector.nonce, sealed: vector.sealed,
                    plaintext: vector.plaintext)
  if (try? open(tampered)) != nil {
    throw CheckFailure(description: "tampered hostRef was accepted")
  }
}

if didFail {
  print("FAILED")
  exit(1)
}
print("all vectors opened")