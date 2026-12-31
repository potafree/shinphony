import Foundation
import LocalAuthentication
import Security

public enum ProtectedPasswordFailure: Error {
  case unavailable, missing, cancelled, busy, interrupted, storage
  indirect case diagnosed(ProtectedPasswordFailure, ProtectedPasswordStage, Int?, Int?)

  // Only fixed identifiers and numeric OS codes cross the channel. Never
  // expose NSError descriptions, query/account data or password bytes.
  public var diagnosticDetails: [String: Any]? {
    guard case let .diagnosed(_, stage, status, laError) = self else { return nil }
    var details: [String: Any] = ["stage": stage.rawValue]
    if let status { details["osStatus"] = status }
    if let laError { details["laError"] = laError }
    return details
  }
}

public enum ProtectedPasswordStage: String {
  case preflight = "biometry_preflight", accessControl = "access_control"
  case add = "item_add", read = "item_read", readback = "save_readback", delete = "item_delete"
}

// External OS inputs only; the shipping adapter still constructs the exact
// ACL/query and does not offer a weak-storage fallback.
struct ProtectedPasswordSystemCalls {
  var preflight: (LAContext) -> (Bool, Int?) = { context in
    var error: NSError?
    let ready = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    return (ready, error?.domain == LAError.errorDomain ? error?.code : nil)
  }
  var accessControl: () -> (SecAccessControl?, Int?) = {
    var error: Unmanaged<CFError>?
    let access = SecAccessControlCreateWithFlags(nil,
      kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .biometryCurrentSet, &error)
    let failure = error?.takeRetainedValue()
    let status = failure.flatMap { CFEqual(CFErrorGetDomain($0), kCFErrorDomainOSStatus) ? CFErrorGetCode($0) : nil }
    return (access, status)
  }
  var add: ([String: Any]) -> OSStatus = { SecItemAdd($0 as CFDictionary, nil) }
  var read: ([String: Any]) -> (OSStatus, Data?) = { query in
    var item: CFTypeRef?
    let status = SecItemCopyMatching(query as CFDictionary, &item)
    return (status, item as? Data)
  }
}

/// This adapter performs the actual gated SecItemCopyMatching. There is no
/// evaluatePolicy-then-ordinary-storage path and no reusable auth context.
public protocol ProtectedPasswordContext: AnyObject {
  func perform(id: String, binding: String, saving: Data?) throws -> Data
  func invalidate()
}

public final class KeychainProtectedPasswordContext: ProtectedPasswordContext {
  public let context = LAContext()
  private let calls: ProtectedPasswordSystemCalls
  /// Whether a save puts the password behind Face ID. Off (#723), it is a plain item: this device only, never in
  /// backups, unreadable while the device is locked. A read finds either kind.
  public let biometry: Bool
  public convenience init(biometry: Bool = true) { self.init(calls: ProtectedPasswordSystemCalls(), biometry: biometry) }
  init(calls: ProtectedPasswordSystemCalls, biometry: Bool = true) {
    self.calls = calls
    self.biometry = biometry
    context.localizedFallbackTitle = ""
    context.localizedReason = "Use this connection’s saved SSH password"
    context.touchIDAuthenticationAllowableReuseDuration = 0
  }
  static func query(id: String, binding: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "net.potafree.shinphony.ssh-password.biometry.v1",
     kSecAttrAccount as String: id + "." + binding,
     kSecAttrSynchronizable as String: false]
  }
  /// The item saved without Face ID. Its own service, so a read of a Face ID item never matches it.
  static func plainQuery(id: String, binding: String) -> [String: Any] {
    [kSecClass as String: kSecClassGenericPassword,
     kSecAttrService as String: "net.potafree.shinphony.ssh-password.v1",
     kSecAttrAccount as String: id + "." + binding,
     kSecAttrSynchronizable as String: false]
  }
  public func perform(id: String, binding: String, saving: Data?) throws -> Data {
    if let saving, !biometry { return try performPlain(id: id, binding: binding, saving: saving) }
    if saving == nil, let plain = try readPlain(id: id, binding: binding) { return plain }
    let (ready, laError) = calls.preflight(context)
    guard ready else {
      throw ProtectedPasswordFailure.diagnosed(.unavailable, .preflight, nil, laError)
    }
    if let saving {
      let (createdAccess, accessStatus) = calls.accessControl()
      guard let access = createdAccess else {
        throw ProtectedPasswordFailure.diagnosed(.unavailable, .accessControl, accessStatus, nil)
      }
      var attributes = Self.query(id: id, binding: binding)
      attributes[kSecAttrAccessControl as String] = access
      attributes[kSecValueData as String] = saving
      // Every save owns a fresh transaction slot. A duplicate must not allow
      // an older item with weaker access control to masquerade as protected.
      let status = calls.add(attributes)
      guard status == errSecSuccess else {
        throw ProtectedPasswordFailure.diagnosed(.storage, .add, Int(status), nil)
      }
    }
    var query = Self.query(id: id, binding: binding)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    query[kSecUseAuthenticationContext as String] = context
    let (status, item) = calls.read(query)
    if status == errSecUserCanceled { throw ProtectedPasswordFailure.diagnosed(.cancelled, .read, Int(status), nil) }
    if status == errSecItemNotFound { throw ProtectedPasswordFailure.diagnosed(.missing, .read, Int(status), nil) }
    guard status == errSecSuccess, let data = item,
          !data.isEmpty, data.count <= 65536 else {
      throw ProtectedPasswordFailure.diagnosed(.unavailable, .read, Int(status), nil)
    }
    if let saving, saving != data {
      throw ProtectedPasswordFailure.diagnosed(.storage, .readback, nil, nil)
    }
    return data
  }
  private func performPlain(id: String, binding: String, saving: Data) throws -> Data {
    var attributes = Self.plainQuery(id: id, binding: binding)
    attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    attributes[kSecValueData as String] = saving
    let status = calls.add(attributes)
    guard status == errSecSuccess else {
      throw ProtectedPasswordFailure.diagnosed(.storage, .add, Int(status), nil)
    }
    guard let data = try readPlain(id: id, binding: binding) else {
      throw ProtectedPasswordFailure.diagnosed(.missing, .readback, nil, nil)
    }
    guard data == saving else { throw ProtectedPasswordFailure.diagnosed(.storage, .readback, nil, nil) }
    return data
  }
  /// Nil when there is no plain item; never asks.
  private func readPlain(id: String, binding: String) throws -> Data? {
    var query = Self.plainQuery(id: id, binding: binding)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    let (status, item) = calls.read(query)
    if status == errSecItemNotFound { return nil }
    guard status == errSecSuccess, let data = item, !data.isEmpty, data.count <= 65536 else {
      throw ProtectedPasswordFailure.diagnosed(.unavailable, .read, Int(status), nil)
    }
    return data
  }
  public func invalidate() { context.invalidate() }
  /// Whether the slot holds a password saved without Face ID. Never asks and returns no data.
  public static func hasPlainItem(id: String, binding: String) -> Bool {
    hasPlainItem(id: id, binding: binding, calls: ProtectedPasswordSystemCalls())
  }
  static func hasPlainItem(id: String, binding: String, calls: ProtectedPasswordSystemCalls) -> Bool {
    var query = plainQuery(id: id, binding: binding)
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    return calls.read(query).0 == errSecSuccess
  }
  /// Removes both kinds of item for the slot.
  public static func delete(id: String, binding: String,
                     remove: ([String: Any]) -> OSStatus = { SecItemDelete($0 as CFDictionary) }) throws {
    for query in [query(id: id, binding: binding), plainQuery(id: id, binding: binding)] {
      let status = remove(query)
      guard status == errSecSuccess || status == errSecItemNotFound else {
        throw ProtectedPasswordFailure.diagnosed(.storage, .delete, Int(status), nil)
      }
    }
  }
}

/// Owns exactly one Keychain request. All lifecycle/result state is main-thread
/// serialized; only the blocking Security call runs on the private queue.
public final class ProtectedPasswordAccess<Context: ProtectedPasswordContext> {
  private final class Request {
    let context: Context
    let epoch: UInt64
    let saving: Bool
    var data: Data?
    var repliedAt: TimeInterval?
    var completion: ((Result<Data?, ProtectedPasswordFailure>) -> Void)?
    var timeout: DispatchWorkItem?
    var deadline: DispatchWorkItem?
    init(_ context: Context, _ epoch: UInt64, _ saving: Bool,
         _ completion: @escaping (Result<Data?, ProtectedPasswordFailure>) -> Void) {
      self.context = context; self.epoch = epoch; self.saving = saving; self.completion = completion
    }
  }
  private let state: () -> HardwareSshApplicationState
  private let makeContext: () -> Context
  private let queue: DispatchQueue
  private let clock: () -> TimeInterval
  private let requestTimeout: TimeInterval
  private let foregroundTimeout: TimeInterval
  private let activeWaitTimeout: TimeInterval
  private final class ActiveWait {
    var resume: ((Bool) -> Void)?
    var timeout: DispatchWorkItem?
    init(_ resume: @escaping (Bool) -> Void) { self.resume = resume }
  }
  private var activeWaits: [ActiveWait] = []
  private var pending: Request?
  private var epoch: UInt64 = 0
  private var closed = false
  public init(state: @escaping () -> HardwareSshApplicationState,
       queue: DispatchQueue = DispatchQueue(label: "net.potafree.shinphony.ssh-password"),
       clock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
       foregroundTimeout: TimeInterval = 10, requestTimeout: TimeInterval = 60,
       activeWaitTimeout: TimeInterval = hardwareSshActiveWaitTimeout, makeContext: @escaping () -> Context) {
    self.state = state; self.queue = queue; self.clock = clock; self.activeWaitTimeout = activeWaitTimeout
    self.foregroundTimeout = foregroundTimeout; self.requestTimeout = requestTimeout; self.makeContext = makeContext
  }
  public func request(id: String, binding: String, saving: Data? = nil,
               completion: @escaping (Result<Data?, ProtectedPasswordFailure>) -> Void) {
    precondition(Thread.isMainThread)
    guard !closed else { completion(.failure(.interrupted)); return }
    switch state() {
    case .active: break
    case .background, .locked: completion(.failure(.interrupted)); return
    case .inactive:
      let wait = ActiveWait { [weak self] active in
        guard let self, active else { completion(.failure(.interrupted)); return }
        self.request(id: id, binding: binding, saving: saving, completion: completion)
      }
      let timeout = DispatchWorkItem { [weak self, weak wait] in
        guard let self, let wait else { return }
        self.endWait(wait, active: false)
      }
      wait.timeout = timeout
      activeWaits.append(wait)
      DispatchQueue.main.asyncAfter(deadline: .now() + activeWaitTimeout, execute: timeout)
      return
    }
    guard pending == nil else { completion(.failure(.busy)); return }
    let request = Request(makeContext(), epoch, saving != nil, completion)
    pending = request
    let deadline = DispatchWorkItem { [weak self, weak request] in
      guard let self, let request, self.pending === request else { return }
      self.finish(request, .failure(.interrupted))
    }
    request.deadline = deadline
    DispatchQueue.main.asyncAfter(deadline: .now() + requestTimeout, execute: deadline)
    queue.async { [weak self, weak request] in
      guard let self, let request else { return }
      let result: Result<Data, ProtectedPasswordFailure>
      do { result = .success(try request.context.perform(id: id, binding: binding, saving: saving)) }
      catch { result = .failure(error as? ProtectedPasswordFailure ?? .storage) }
      let repliedAt = self.clock()
      DispatchQueue.main.async { [weak self, weak request] in
        guard let self, let request, self.pending === request else { return }
        guard request.epoch == self.epoch else { self.finish(request, .failure(.interrupted)); return }
        switch result {
        case .failure(let error): self.finish(request, .failure(error))
        case .success(let data):
          request.data = request.saving ? nil : data
          request.repliedAt = repliedAt
          switch self.state() {
          case .active: self.deliver(request)
          case .inactive: self.awaitActive(request)
          case .background, .locked: self.invalidate()
          }
        }
      }
    }
  }
  private func endWait(_ wait: ActiveWait, active: Bool) {
    guard let resume = wait.resume else { return }
    wait.resume = nil
    wait.timeout?.cancel(); wait.timeout = nil
    activeWaits.removeAll { $0 === wait }
    resume(active)
  }
  public func didBecomeActive() {
    precondition(Thread.isMainThread)
    if state() == .active { for wait in activeWaits { endWait(wait, active: true) } }
    if let request = pending, request.repliedAt != nil, state() == .active { deliver(request) }
  }
  public func invalidate() {
    precondition(Thread.isMainThread)
    epoch &+= 1
    for wait in activeWaits { endWait(wait, active: false) }
    if let request = pending { finish(request, .failure(.interrupted)) }
  }
  public func close() { closed = true; invalidate() }
  /// Cancellation can resolve the Flutter request before the blocking Security
  /// call has unwound. Cleanup is queued AFTER that call, so a late SecItemAdd
  /// cannot recreate an orphan after Dart removes its ownership journal.
  public func cleanup(_ operation: @escaping () throws -> Void,
               completion: @escaping (Result<Void, ProtectedPasswordFailure>) -> Void) {
    precondition(Thread.isMainThread)
    var reply: ((Result<Void, ProtectedPasswordFailure>) -> Void)? = completion
    let timeout = DispatchWorkItem {
      let finish = reply; reply = nil; finish?(.failure(.storage))
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + requestTimeout, execute: timeout)
    queue.async {
      let result: Result<Void, ProtectedPasswordFailure>
      do { try operation(); result = .success(()) }
      catch { result = .failure(error as? ProtectedPasswordFailure ?? .storage) }
      DispatchQueue.main.async {
        timeout.cancel()
        let finish = reply; reply = nil; finish?(result)
      }
    }
  }
  /// A read whose handoff sees `.inactive` waits for the next
  /// `didBecomeActive`, bounded by [foregroundTimeout] (M99).
  private func awaitActive(_ request: Request) {
    guard request.timeout == nil else { return }
    let timeout = DispatchWorkItem { [weak self, weak request] in
      guard let self, let request, self.pending === request else { return }
      self.finish(request, .failure(.interrupted))
    }
    request.timeout = timeout
    DispatchQueue.main.asyncAfter(deadline: .now() + foregroundTimeout, execute: timeout)
  }
  private func deliver(_ request: Request) {
    if request.repliedAt != nil, request.epoch == epoch, !closed, state() == .inactive {
      awaitActive(request); return
    }
    guard let repliedAt = request.repliedAt, state() == .active,
          request.epoch == epoch, !closed,
          clock() - repliedAt >= 0, clock() - repliedAt < foregroundTimeout else {
      finish(request, .failure(.interrupted)); return
    }
    finish(request, .success(request.data))
  }
  private func finish(_ request: Request, _ result: Result<Data?, ProtectedPasswordFailure>) {
    guard pending === request else { return }
    request.context.invalidate(); request.timeout?.cancel(); request.deadline?.cancel()
    let completion = request.completion
    request.completion = nil; request.data = nil; pending = nil
    completion?(result)
  }
  deinit {
    for wait in activeWaits { wait.timeout?.cancel(); wait.resume?(false) }
    pending?.context.invalidate(); pending?.timeout?.cancel(); pending?.deadline?.cancel()
    pending?.completion?(.failure(.interrupted))
  }
}
