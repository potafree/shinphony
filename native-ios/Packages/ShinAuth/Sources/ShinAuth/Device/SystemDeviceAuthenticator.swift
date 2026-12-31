import Foundation
@preconcurrency import LocalAuthentication
@preconcurrency import ShinAuthShared
import ShinKit

/// `DeviceAuthenticator` over `DeviceBiometrics`, the call the Flutter app ships. `makeContext` is the seam for host
/// tests (an `LAContext` subclass); the default is a fresh `LAContext` per call.
public struct SystemDeviceAuthenticator: DeviceAuthenticator {
    private let makeContext: @Sendable () -> LAContext

    public init(makeContext: @escaping @Sendable () -> LAContext = { LAContext() }) {
        self.makeContext = makeContext
    }

    public func biometryKind() async -> BiometryKind {
        BiometryKind(rawValue: DeviceBiometrics.kind(makeContext())) ?? .none
    }

    public func authenticate(reason: String) async -> UnlockOutcome {
        let context = UncheckedBox(makeContext())
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<UnlockOutcome, Never>) in
                DeviceBiometrics.authenticate(reason: reason, context: context.value) { ok, error in
                    continuation.resume(returning: ok ? .unlocked : Self.outcome(error))
                }
            }
        } onCancel: {
            context.value.invalidate()
        }
    }

    static func outcome(_ error: (any Error)?) -> UnlockOutcome {
        guard let error = error as? LAError else { return .unavailable }
        switch error.code {
        case .userCancel, .userFallback: return .cancelled
        case .systemCancel, .appCancel, .invalidContext: return .interrupted
        default: return .unavailable
        }
    }
}
