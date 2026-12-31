import Foundation
import LocalAuthentication

/// The plain Face ID call behind Settings › Security: biometrics with the device passcode as fallback. Answers only
/// yes or no; no key material is involved.
public enum DeviceBiometrics {
  /// `faceID`, `touchID`, `opticID` or `none`. Never prompts.
  public static func kind(_ context: LAContext = LAContext()) -> String {
    var error: NSError?
    guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
      return "none"
    }
    switch context.biometryType {
    case .faceID: return "faceID"
    case .touchID: return "touchID"
    case .opticID: return "opticID"
    default: return "none"
    }
  }

  /// Prompts. `reply` runs on a private queue of LocalAuthentication.
  public static func authenticate(reason: String, context: LAContext = LAContext(),
                                  reply: @escaping (Bool, Error?) -> Void) {
    context.localizedFallbackTitle = "Use Passcode"
    context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason, reply: reply)
  }
}
