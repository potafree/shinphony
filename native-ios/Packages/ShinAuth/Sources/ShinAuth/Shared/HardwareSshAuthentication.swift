import Foundation
import LocalAuthentication

/// A foreground handoff, not permission to authenticate in the background.
/// All state changes and completions are serialized on the main thread.
public enum HardwareSshApplicationState { case active, inactive, background, locked }

public struct HardwareSshAuthFailure: Error {
  public let code: String
  public let message: String
  public let reason: String
  public var systemCode: Int? = nil

  public static func foreground(_ reason: String) -> Self {
    Self(code: "foreground_required", message: "SSH authentication was interrupted. Open and unlock Shinphony, then retry.", reason: reason)
  }
  public static let busy = Self(code: "biometry_busy", message: "Another biometric request is running. Finish it, then retry.", reason: "concurrent_request")
  public static let released = Self(code: "biometry_interrupted", message: "SSH authentication ended. Retry from the current connection.", reason: "released")
  public static func evaluation(_ error: Error?) -> Self {
    let error = error as NSError?
    let value = error?.domain == LAError.errorDomain ? error.flatMap { LAError.Code(rawValue: $0.code) } : nil
    let code: String, message: String, reason: String
    switch value {
    case .userCancel, .userFallback:
      code = "biometry_cancelled"; reason = "user_cancelled"
      message = "Biometric confirmation was cancelled. Retry when ready."
    case .systemCancel:
      code = "biometry_interrupted"; reason = "system_cancelled"
      message = "The system interrupted biometric confirmation. Return to Shinphony and retry."
    case .appCancel, .invalidContext:
      code = "biometry_interrupted"; reason = "context_cancelled"
      message = "Biometric confirmation was interrupted. Retry from the current connection."
    case .biometryLockout:
      code = "biometry_locked_out"; reason = "locked_out"
      message = "Biometrics are locked. Unlock the device with its passcode, then retry."
    case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet:
      code = "biometry_unavailable"; reason = "unavailable"
      message = "Set up Face ID or Touch ID and a device passcode, then retry."
    default:
      code = "biometry_failed"; reason = "authentication_failed"
      message = "Biometric confirmation failed. Retry Face ID or Touch ID."
    }
    return Self(code: code, message: message, reason: reason, systemCode: error?.code)
  }
}

/// What one authenticate call decided, for the App's trace: a reuse of the
/// cached confirmation (with its age) or a prompt and why there was no cache.
/// Fixed identifiers and seconds only (TR4).
public struct HardwareSshUnlockDecision {
  public let reused: Bool
  public let why: String?
  public let ageSeconds: TimeInterval?

  public static let none = Self(reused: false, why: nil, ageSeconds: nil)

  public var fields: [String: Any] {
    var fields: [String: Any] = ["reused": reused]
    if let why { fields["why"] = why }
    if let ageSeconds { fields["age_s"] = ageSeconds }
    return fields
  }
}

public protocol HardwareSshBiometricContext: AnyObject {
  func availabilityFailure() -> HardwareSshAuthFailure?
  func evaluate(_ reply: @escaping (Bool, Error?) -> Void)
  func invalidate()
}

/// The shipping LAContext adapter; tests inject only the external OS inputs.
public final class DeviceHardwareSshBiometricContext: HardwareSshBiometricContext {
  public let context = LAContext()
  public init() { context.localizedFallbackTitle = "" }
  public func availabilityFailure() -> HardwareSshAuthFailure? {
    var error: NSError?
    return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
      ? nil : .evaluation(error)
  }
  public func evaluate(_ reply: @escaping (Bool, Error?) -> Void) {
    context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
      localizedReason: "Use your hardware SSH key", reply: reply)
  }
  public func invalidate() { context.invalidate() }
}

/// How long a key operation or protected password read waits for the app to be
/// `active` again (the return transition), at the start and at the end (M99).
/// 10 s like `foregroundWaitTimeout`: TF 193's second `.inactive` lasted ~3.1 s,
/// right at the old 3 s bound.
public let hardwareSshActiveWaitTimeout: TimeInterval = 10
/// Upper bound on an in-flight `LAContext.evaluatePolicy` callback (#896).
/// Bounds dropped/hung OS biometric replies so `pending` never deadlocks the app.
public let hardwareSshEvaluationTimeout: TimeInterval = 45

public final class HardwareSshAuthentication<Context: HardwareSshBiometricContext> {
  private final class Request {
    let epoch: UInt64
    let context: Context
    var completion: ((Result<Context, HardwareSshAuthFailure>) -> Void)?
    var confirmedAt: TimeInterval?
    var timeout: DispatchWorkItem?
    var evaluationTimeout: DispatchWorkItem?
    init(epoch: UInt64, context: Context,
         completion: @escaping (Result<Context, HardwareSshAuthFailure>) -> Void) {
      self.epoch = epoch; self.context = context; self.completion = completion
    }
  }
  private let state: () -> HardwareSshApplicationState
  private let clock: () -> TimeInterval
  private let makeContext: () -> Context
  private let foregroundWaitTimeout: TimeInterval
  private let activeWaitTimeout: TimeInterval
  private let evaluationTimeout: TimeInterval
  private final class ActiveWaiter {
    var body: ((HardwareSshAuthFailure?) -> Void)?
    var timeout: DispatchWorkItem?
    init(_ body: @escaping (HardwareSshAuthFailure?) -> Void) { self.body = body }
  }
  private var activeWaiters: [ActiveWaiter] = []
  private var pending: Request?
  private var cached: (context: Context, confirmedAt: TimeInterval)?
  /// How long one confirmation covers key use (plan U1). Set from Settings ›
  /// Security through the Flutter channel; 0 asks on every connection.
  public private(set) var cacheWindow: TimeInterval = 900
  public private(set) var maxAge: TimeInterval = 0
  public private(set) var keepOpen = false
  /// Set while the app is away; a long away period ends the window.
  private var awaySince: TimeInterval?
  private var closed = false
  public private(set) var generation: UInt64 = 0
  /// The last confirmation in this process; dropping the cache keeps it.
  private var lastConfirmedAt: TimeInterval?
  /// Why the cache is empty, until the next confirmation fills it.
  private var emptyBecause = "cold_start"
  private var resignCount = 0

  public init(state: @escaping () -> HardwareSshApplicationState,
       clock: @escaping () -> TimeInterval = { Double(clock_gettime_nsec_np(CLOCK_MONOTONIC)) / 1_000_000_000 },
       foregroundWaitTimeout: TimeInterval = 10,
       activeWaitTimeout: TimeInterval = hardwareSshActiveWaitTimeout,
       evaluationTimeout: TimeInterval = hardwareSshEvaluationTimeout,
       makeContext: @escaping () -> Context) {
    self.state = state; self.clock = clock; self.makeContext = makeContext
    self.foregroundWaitTimeout = foregroundWaitTimeout
    self.activeWaitTimeout = activeWaitTimeout
    self.evaluationTimeout = max(0, evaluationTimeout)
  }

  /// Runs [body] with nil once the app is active: at once when active, on
  /// `didBecomeActive` when the app is `.inactive` (the return transition),
  /// within [activeWaitTimeout]. Background, locked, a closed signer or an
  /// expired wait answer a named failure instead, exactly once.
  public func whenActive(_ body: @escaping (HardwareSshAuthFailure?) -> Void) {
    precondition(Thread.isMainThread)
    guard !closed else { body(.released); return }
    switch state() {
    case .active: body(nil)
    case .background: body(.foreground("request_background"))
    case .locked: body(.foreground("request_locked"))
    case .inactive:
      let waiter = ActiveWaiter(body)
      let timeout = DispatchWorkItem { [weak self, weak waiter] in
        guard let self, let waiter else { return }
        self.endWait(waiter, .foreground("inactive_wait_timeout"))
      }
      waiter.timeout = timeout
      activeWaiters.append(waiter)
      DispatchQueue.main.asyncAfter(deadline: .now() + activeWaitTimeout, execute: timeout)
    }
  }

  /// [hasOpenWindow], asked once the app is active (see [whenActive]).
  public func openWindowWhenActive(_ reply: @escaping (Bool) -> Void) {
    whenActive { [weak self] failure in reply(failure == nil && self?.hasOpenWindow == true) }
  }

  private func endWait(_ waiter: ActiveWaiter, _ failure: HardwareSshAuthFailure?) {
    guard let body = waiter.body else { return }
    waiter.body = nil
    waiter.timeout?.cancel(); waiter.timeout = nil
    activeWaiters.removeAll { $0 === waiter }
    body(failure)
  }

  private func endWaits(_ failure: HardwareSshAuthFailure?) {
    for waiter in activeWaiters { endWait(waiter, failure) }
  }

  /// [force] is "Always ask for this key": it asks even inside the window and
  /// leaves another key's confirmation alone.
  public func authenticate(force: Bool = false, _ completion: @escaping (Result<Context, HardwareSshAuthFailure>) -> Void) {
    authenticateExplained(force: force) { result, _ in completion(result) }
  }

  /// [authenticate], plus what it decided (reuse or prompt, and why).
  public func authenticateExplained(force: Bool = false,
                             _ completion: @escaping (Result<Context, HardwareSshAuthFailure>, HardwareSshUnlockDecision) -> Void) {
    whenActive { [weak self] failure in
      guard let self else { completion(.failure(.released), .none); return }
      if let failure { completion(.failure(failure), .none); return }
      self.authenticateActive(force: force, completion)
    }
  }

  private func authenticateActive(force: Bool,
                                  _ completion: @escaping (Result<Context, HardwareSshAuthFailure>, HardwareSshUnlockDecision) -> Void) {
    guard !closed else { completion(.failure(.released), .none); return }
    guard state() == .active else { completion(.failure(.foreground("request_not_active")), .none); return }
    guard pending == nil else { completion(.failure(.busy), .none); return }
    if !force, cacheWindow > 0, let cached {
      // A reply older than the clock is reused proof only while the clock still
      // agrees with it. Negative age (clock went back) is never proof.
      let age = clock() - cached.confirmedAt
      if age >= 0 && (maxAge <= 0 || age < maxAge) {
        completion(.success(cached.context), HardwareSshUnlockDecision(reused: true, why: nil, ageSeconds: age)); return
      }
      cached.context.invalidate(); self.cached = nil
      emptyBecause = "expired"
    }
    let decision = HardwareSshUnlockDecision(
      reused: false,
      why: force ? "always_ask_key" : cacheWindow <= 0 ? "policy_every" : emptyBecause,
      ageSeconds: lastConfirmedAt.map { clock() - $0 })
    let context = makeContext()
    if let failure = context.availabilityFailure() {
      context.invalidate(); completion(.failure(failure), decision); return
    }
    let request = Request(epoch: generation, context: context) { completion($0, decision) }
    pending = request // Strongly retain LAContext until its asynchronous reply.
    let watchdog = DispatchWorkItem { [weak self, weak request] in
      guard let self, let request, self.pending === request, request.confirmedAt == nil else { return }
      self.fail(request, .foreground("evaluation_timeout"))
    }
    request.evaluationTimeout = watchdog
    DispatchQueue.main.asyncAfter(deadline: .now() + evaluationTimeout, execute: watchdog)
    context.evaluate { [weak self, weak request] ok, error in
      // Capture the monotonic reply time before hopping queues. A busy main
      // thread must not turn an old successful evaluation into fresh proof.
      let repliedAt = self?.clock()
      DispatchQueue.main.async { [weak self, weak request] in
        guard let self, let request, self.pending === request else { return }
        request.evaluationTimeout?.cancel(); request.evaluationTimeout = nil
        guard request.epoch == self.generation else {
          self.fail(request, .foreground("epoch_changed")); return
        }
        guard ok, error == nil else { self.fail(request, .evaluation(error)); return }
        // Duplicate/late framework replies must not restart a foreground wait.
        guard request.confirmedAt == nil else { return }
        guard let repliedAt else { self.fail(request, .foreground("expired_reply")); return }
        let age = self.clock() - repliedAt
        guard age >= 0 && age < 300 else { self.fail(request, .foreground("expired_reply")); return }
        request.confirmedAt = repliedAt
        switch self.state() {
        case .active: self.deliver(request)
        case .inactive: self.awaitActive(request)
        case .background, .locked: self.invalidate(reason: "not_foreground")
        }
      }
    }
  }

  public func didBecomeActive() {
    precondition(Thread.isMainThread)
    // A long trip away ends the window; a short one keeps it (plan U1).
    if let away = awaySince {
      awaySince = nil
      if !keepOpen && (cacheWindow <= 0 || clock() - away >= cacheWindow) {
        drop(because: "closed_away")
        generation &+= 1
      }
    }
    if state() == .active { endWaits(nil) }
    guard let request = pending, request.confirmedAt != nil else { return }
    // A notification alone cannot grant authentication: query actual state.
    guard state() == .active else { return }
    deliver(request)
  }

  /// Leaving the foreground ends an in-flight request but not the window. The
  /// away time is checked on return, so a short trip to another app keeps the
  /// one confirmation the user already gave.
  public func didEnterBackground() {
    precondition(Thread.isMainThread)
    awaySince = clock()
    generation &+= 1
    endWaits(.foreground("background"))
    if let request = pending { fail(request, .foreground("background")) }
  }

  /// Settings › Security: the window length, or 0 for "Every connection".
  public func configure(cacheWindow seconds: TimeInterval, maxAge: TimeInterval = 0, keepOpen: Bool = false) {
    precondition(Thread.isMainThread)
    let wasKeepOpen = self.keepOpen
    cacheWindow = max(0, seconds)
    self.maxAge = max(0, maxAge)
    self.keepOpen = keepOpen && self.maxAge > 0
    guard cacheWindow <= 0 || wasKeepOpen && !self.keepOpen else { return }
    drop(because: "closed_settings")
  }

  /// The Face ID sheet makes the app inactive: a key operation that saw this
  /// with a cached confirmation most likely made iOS ask again (C4).
  public func didResignActive() {
    precondition(Thread.isMainThread)
    resignCount &+= 1
  }

  public struct OperationMark {
    fileprivate let start: TimeInterval; fileprivate let resigns: Int
    fileprivate var signEnd: TimeInterval?; fileprivate var signInactive = false
  }

  public func beginOperation() -> OperationMark {
    precondition(Thread.isMainThread)
    return OperationMark(start: clock(), resigns: resignCount)
  }

  /// The Secure Enclave call returned: the mark keeps its duration and whether
  /// the app went inactive during it, so the wait for `active` that follows
  /// (see [whenOperationEnds]) is reported apart as `wait_ms` and never as
  /// "inactive during the signature".
  public func endSigning(_ mark: OperationMark) -> OperationMark {
    precondition(Thread.isMainThread)
    var signed = mark
    signed.signEnd = clock(); signed.signInactive = resignCount != mark.resigns
    return signed
  }

  /// `ms` the signature took (`inactive`: the app went inactive during it) and
  /// `wait_ms` the wait for active after it. A mark that never ended its
  /// signature reports the whole time as `ms`.
  public func operationFacts(_ mark: OperationMark) -> [String: Any] {
    precondition(Thread.isMainThread)
    let now = clock()
    let signEnd = mark.signEnd ?? now
    let inactive = mark.signEnd == nil ? resignCount != mark.resigns : mark.signInactive
    return ["ms": Int(((signEnd - mark.start) * 1000).rounded()),
            "wait_ms": Int(((now - signEnd) * 1000).rounded()),
            "inactive": inactive]
  }

  private func drop(because why: String) {
    guard let cached else { return }
    cached.context.invalidate(); self.cached = nil
    emptyBecause = why
  }

  public func deviceLocked() {
    precondition(Thread.isMainThread)
    if keepOpen {
      endWaits(.foreground("device_locked"))
      if let request = pending { fail(request, .foreground("device_locked")) }
      return
    }
    invalidate(reason: "device_locked")
  }

  /// No prompt and no key material: may a silent refresh sign right now?
  public var hasOpenWindow: Bool {
    precondition(Thread.isMainThread)
    guard state() == .active, cacheWindow > 0, let cached else { return false }
    let age = clock() - cached.confirmedAt
    guard age >= 0 else { return false }
    if maxAge > 0 && age >= maxAge { return false }
    if !keepOpen, let awaySince, clock() - awaySince >= cacheWindow { return false }
    return !closed
  }

  /// Background, protected-data loss and disposal invalidate the epoch/cache.
  public func invalidate(reason: String) {
    precondition(Thread.isMainThread)
    generation &+= 1
    drop(because: reason == "device_locked" || reason == "lock_now" ? "closed_lock" : "closed_away")
    awaySince = nil
    endWaits(reason == "released" ? .released : .foreground(reason))
    if let request = pending { fail(request, .foreground(reason)) }
  }

  public func close() {
    precondition(Thread.isMainThread)
    closed = true
    invalidate(reason: "released")
  }

  /// The post-Keychain/signing boundary: the result of a key operation that
  /// started at [epoch] is delivered with nil once the app is active and the
  /// epoch is unchanged. An `.inactive` at the end (iOS goes active → inactive
  /// → active again in the first seconds back) waits like [whenActive];
  /// background, lock, a new epoch or a closed signer fail, exactly once.
  public func whenOperationEnds(epoch: UInt64, _ body: @escaping (HardwareSshAuthFailure?) -> Void) {
    precondition(Thread.isMainThread)
    guard epoch == generation else { body(.foreground("epoch_changed")); return }
    whenActive { [weak self] failure in
      guard let self else { body(.released); return }
      if let failure { body(failure); return }
      body(epoch == self.generation ? nil : .foreground("epoch_changed"))
    }
  }

  /// A confirmed request whose handoff sees `.inactive` waits for the next
  /// `didBecomeActive`, bounded by [foregroundWaitTimeout].
  private func awaitActive(_ request: Request) {
    guard request.timeout == nil else { return }
    let timeout = DispatchWorkItem { [weak self, weak request] in
      guard let self, let request, self.pending === request else { return }
      self.fail(request, .foreground("inactive_timeout"))
    }
    request.timeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + foregroundWaitTimeout, execute: timeout)
  }

  private func deliver(_ request: Request) {
    guard pending === request else { return }
    guard let confirmed = request.confirmedAt, request.epoch == generation else {
      fail(request, .foreground("invalid_handoff")); return
    }
    switch state() {
    case .active: break
    case .inactive: awaitActive(request); return
    case .background, .locked: fail(request, .foreground("invalid_handoff")); return
    }
    let age = clock() - confirmed
    guard age >= 0 && age < 300 else { fail(request, .foreground("expired_handoff")); return }
    // The existing 300-second window starts at the successful LA reply, not
    // at activation or cache use. Waiting cannot extend the authorization.
    cached = (request.context, confirmed)
    lastConfirmedAt = confirmed
    finish(request, .success(request.context))
  }
  private func fail(_ request: Request, _ failure: HardwareSshAuthFailure) {
    guard pending === request else { return }
    request.context.invalidate()
    finish(request, .failure(failure))
  }
  private func finish(_ request: Request, _ result: Result<Context, HardwareSshAuthFailure>) {
    request.evaluationTimeout?.cancel(); request.evaluationTimeout = nil
    request.timeout?.cancel(); request.timeout = nil
    let completion = request.completion
    request.completion = nil; pending = nil
    completion?(result)
  }
  deinit {
    for waiter in activeWaiters { waiter.timeout?.cancel(); waiter.body?(.released) }
    cached?.context.invalidate()
    pending?.evaluationTimeout?.cancel()
    pending?.timeout?.cancel()
    pending?.context.invalidate()
    pending?.completion?(.failure(.released))
  }
}
