import Foundation
@preconcurrency import LocalAuthentication
import Security
import ShinAuth
@preconcurrency import ShinAuthShared

/// Software P-256 keys in memory behind the Secure Enclave backend's protocol: the store under test runs its real
/// path, only the enclave is replaced. Counts private key reads; `onKeyUse` runs on the store's queue at each read.
public final class SoftwareDeviceKeyBackend: DeviceKeyBackend, @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: (key: SecKey, biometry: Bool)] = [:]
    private var records: [String: String] = [:]
    private var reads = 0
    private var hook: (@Sendable () -> Void)?

    public init() {}

    /// False makes the backend behave like a device without a Secure Enclave.
    public var secureEnclaveAvailable: Bool {
        get { lock.withLock { enclave } }
        set { lock.withLock { enclave = newValue } }
    }
    private var enclave = true
    /// Thrown by the next creates (a Keychain refusal with its status).
    public var createFailure: (any Error)? {
        get { lock.withLock { failure } }
        set { lock.withLock { failure = newValue } }
    }
    private var failure: (any Error)?

    public var canCreateKeys: Bool { secureEnclaveAvailable }

    public var privateKeyReads: Int { lock.withLock { reads } }

    /// Thrown by the next private key reads instead of the key (a Keychain lookup refusal with its status).
    public var keyFailure: (any Error)? {
        get { lock.withLock { lookupFailure } }
        set { lock.withLock { lookupFailure = newValue } }
    }
    private var lookupFailure: (any Error)?

    public func onKeyUse(_ hook: (@Sendable () -> Void)?) { lock.withLock { self.hook = hook } }

    public func cachedPublicKey(id: String) throws -> String? { lock.withLock { records[id] } }

    public func opensWithoutBiometry(id: String) -> Bool { lock.withLock { keys[id].map { !$0.biometry } ?? false } }

    public func create(id: String, context: LAContext, biometry: Bool) throws -> String {
        try lock.withLock {
            if let failure { throw failure }
            if let existing = keys[id] { return try HardwareSshKeychain.publicKey(existing.key) }
            guard records[id] == nil else { throw HardwareSshKeyError.unavailable }
            let attributes: [String: Any] = [kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
                                             kSecAttrKeySizeInBits as String: 256]
            guard let key = SecKeyCreateRandomKey(attributes as CFDictionary, nil) else {
                throw HardwareSshKeyError.unavailable
            }
            let line = try HardwareSshKeychain.publicKey(key)
            keys[id] = (key, biometry)
            records[id] = line
            return line
        }
    }

    public func key(id: String, context: LAContext?) throws -> SecKey {
        let (found, hook, failure) = lock.withLock { () -> (SecKey?, (@Sendable () -> Void)?, (any Error)?) in
            reads += 1
            return (keys[id]?.key, self.hook, lookupFailure)
        }
        hook?()
        if let failure { throw failure }
        guard let found else { throw HardwareSshKeyLookupFailure(stage: "copy", status: Int(errSecItemNotFound)) }
        return found
    }

    public func delete(id: String) -> Bool {
        lock.withLock {
            keys[id] = nil
            records[id] = nil
            return true
        }
    }
}

/// Face ID answers for the device key coordinator, in order (the last one repeats). Counts contexts made and
/// evaluations, so a test can assert that an operation asked nothing.
public final class BiometricScript: @unchecked Sendable {
    public enum Answer: Sendable {
        case confirm
        case cancel
        case unavailable
    }

    private let lock = NSLock()
    private var answers: [Answer]
    private var made = 0
    private var evaluated = 0

    public init(_ answers: [Answer] = [.confirm]) {
        self.answers = answers
    }

    public var contextsMade: Int { lock.withLock { made } }
    public var evaluations: Int { lock.withLock { evaluated } }

    public func makeContext() -> ScriptedBiometricContext {
        lock.withLock { made += 1 }
        return ScriptedBiometricContext(script: self)
    }

    fileprivate func next() -> Answer {
        lock.withLock {
            evaluated += 1
            return answers.count > 1 ? answers.removeFirst() : answers.first ?? .confirm
        }
    }
}

public final class ScriptedBiometricContext: DeviceKeyBiometricContext {
    private let script: BiometricScript
    public let authorization = LAContext()

    init(script: BiometricScript) {
        self.script = script
    }

    public func availabilityFailure() -> HardwareSshAuthFailure? { nil }

    public func evaluate(_ reply: @escaping (Bool, Error?) -> Void) {
        let answer = script.next()
        let box = ReplyBox(reply)
        DispatchQueue.global().async {
            switch answer {
            case .confirm: box.reply(true, nil)
            case .cancel: box.reply(false, LAError(.userCancel))
            case .unavailable: box.reply(false, LAError(.biometryNotAvailable))
            }
        }
    }

    public func invalidate() {}
}

private final class ReplyBox: @unchecked Sendable {
    let reply: (Bool, Error?) -> Void

    init(_ reply: @escaping (Bool, Error?) -> Void) {
        self.reply = reply
    }
}

/// Keychain answers for the protected password request owner, with items in memory. `hold()` makes the next Keychain
/// call block until `release()`, after calling `entered`, so a test can cancel while a write is in flight. `events`
/// records the order of Keychain calls and deletes.
public final class PasswordScript: @unchecked Sendable {
    public enum Answer: Sendable {
        case confirm
        case cancel
    }

    private let lock = NSLock()
    private var answers: [Answer]
    private var items: [String: Data] = [:]
    private var log: [String] = []
    private var gate: DispatchSemaphore?
    private var entered: (@Sendable () -> Void)?

    public init(_ answers: [Answer] = [.confirm]) {
        self.answers = answers
    }

    public var events: [String] { lock.withLock { log } }

    public func hold(entered: @escaping @Sendable () -> Void) {
        lock.withLock {
            gate = DispatchSemaphore(value: 0)
            self.entered = entered
        }
    }

    public func release() {
        let gate = lock.withLock { () -> DispatchSemaphore? in
            defer { self.gate = nil }
            return self.gate
        }
        gate?.signal()
    }

    public func makeContext() -> ScriptedPasswordContext { ScriptedPasswordContext(script: self) }

    public func delete(id: String, binding: String) throws {
        lock.withLock {
            log.append("delete")
            items[id + "." + binding] = nil
        }
    }

    public func stored(id: String, binding: String) -> Bool { lock.withLock { items[id + "." + binding] != nil } }

    fileprivate func perform(id: String, binding: String, saving: Data?) throws -> Data {
        let (gate, entered) = lock.withLock { () -> (DispatchSemaphore?, (@Sendable () -> Void)?) in
            log.append(saving == nil ? "read" : "save")
            return (self.gate, self.entered)
        }
        if let gate {
            entered?()
            gate.wait()
        }
        return try lock.withLock {
            defer { log.append("keychain_done") }
            if let saving { items[id + "." + binding] = saving }
            let answer = answers.count > 1 ? answers.removeFirst() : answers.first ?? .confirm
            if answer == .cancel {
                throw ProtectedPasswordFailure.diagnosed(.cancelled, .read, Int(errSecUserCanceled), nil)
            }
            guard let data = items[id + "." + binding] else {
                throw ProtectedPasswordFailure.diagnosed(.missing, .read, Int(errSecItemNotFound), nil)
            }
            return data
        }
    }
}

public final class ScriptedPasswordContext: ProtectedPasswordContext, SendableMetatype {
    private let script: PasswordScript

    init(script: PasswordScript) {
        self.script = script
    }

    public func perform(id: String, binding: String, saving: Data?) throws -> Data {
        try script.perform(id: id, binding: binding, saving: saving)
    }

    public func invalidate() {}
}
