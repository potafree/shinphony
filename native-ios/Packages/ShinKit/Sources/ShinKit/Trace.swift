/// A step of the tap trace (`connect`, `unlock`, `decide`, …). The closed list is owned by `ShinTrace` and shared with
/// Hook; this type only carries the name.
public struct TraceStep: RawRepresentable, Sendable, Hashable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

/// Why a traced path stopped or branched. Each package declares its own `enum …: TraceReason, CaseIterable`, one case
/// per early return (TR1), and a test checks its codes against `ShinTrace`'s list.
public protocol TraceReason: Sendable {
    var step: TraceStep { get }
    /// The code inside the step, e.g. `needs_user`. Recorded as `<step>.<code>`.
    var code: String { get }
}

/// How one traced step ended.
public enum TraceOutcome: String, Sendable, Hashable, CaseIterable {
    case ok
    case skip
    case fail
    case retry
}

/// The outcomes that are not `ok`. An entry with one of these cannot be built without a reason.
public enum TraceStop: Sendable, Hashable, CaseIterable {
    case skip
    case fail
    case retry

    public var outcome: TraceOutcome {
        switch self {
        case .skip: .skip
        case .fail: .fail
        case .retry: .retry
        }
    }
}

/// A value in a trace entry's data. Never a host name, user name, path or terminal text.
public enum TraceValue: Sendable, Hashable {
    case string(String)
    case int(Int)
    case bool(Bool)
}

/// One record of the trace. Built only through `passed` and `stopped`, so every early return carries its reason.
public struct TraceEntry: Sendable, Hashable {
    public let step: TraceStep
    public let outcome: TraceOutcome
    /// `<step>.<code>`, or nil for a plain `ok`.
    public let reason: String?
    /// The event the step belongs to (Hook's 64-hex id or an `in-…` id), when there is one.
    public let event: String?
    public let session: String?
    public let data: [String: TraceValue]

    /// A step that went through.
    public static func passed(
        _ step: TraceStep, event: String? = nil, session: String? = nil, data: [String: TraceValue] = [:]
    ) -> TraceEntry {
        TraceEntry(step: step, outcome: .ok, reason: nil, event: event, session: session, data: data)
    }

    /// A step that went through and names which branch it took (e.g. which gesture started the tap).
    public static func passed(
        reason: any TraceReason, event: String? = nil, session: String? = nil, data: [String: TraceValue] = [:]
    ) -> TraceEntry {
        TraceEntry(
            step: reason.step, outcome: .ok, reason: "\(reason.step.rawValue).\(reason.code)",
            event: event, session: session, data: data)
    }

    /// An early return. `reason` has no default: the call site must say why (TR1).
    public static func stopped(
        _ stop: TraceStop, reason: any TraceReason,
        event: String? = nil, session: String? = nil, data: [String: TraceValue] = [:]
    ) -> TraceEntry {
        TraceEntry(
            step: reason.step, outcome: stop.outcome, reason: "\(reason.step.rawValue).\(reason.code)",
            event: event, session: session, data: data)
    }
}

/// Where trace entries go. `ShinTrace` implements it. Recording never throws, never blocks on I/O and may be called
/// from any task.
public protocol TraceSink: Sendable {
    func record(_ entry: TraceEntry)
}
