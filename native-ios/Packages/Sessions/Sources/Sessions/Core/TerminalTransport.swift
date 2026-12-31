import Foundation

/// How a transport ended: normal EOF (with the remote exit code if known)
/// or a failure to deliver more bytes.
public enum TransportClose: Equatable, Sendable {
    case ended(exitCode: Int32?)
    case failed(String)
}

/// A byte channel a `RemoteTerminalSource` rides on. Production uses
/// `ByteChannelTransport` (App/Wiring); tests use a scripted fake.
/// Callbacks fire on whatever queue the transport delivers on — sources
/// are not internally synchronized beyond their caller (same contract as
/// SP-09's replay/echo sources).
public protocol TerminalTransport: AnyObject {
    var onReceive: ((Data) -> Void)? { get set }
    var onStderrReceive: ((Data) -> Void)? { get set }
    var onClose: ((TransportClose) -> Void)? { get set }
    func send(_ data: Data)
    func close()
    func resize(columns: Int, rows: Int)
}

extension TerminalTransport {
    public func resize(columns: Int, rows: Int) {}
}

/// PTY source (SP-07): bytes from the transport go to `onOutput`, `send`
/// writes to the transport, `resize` forwards window size. Transport
/// ending moves the source to `.disconnected` (PTY has no detach state).
public final class PTYSource: RemoteTerminalSource {
    public var onOutput: ((Data) -> Void)?
    public var onStateChange: ((SourceState) -> Void)?
    public private(set) var state: SourceState = .idle {
        didSet { onStateChange?(state) }
    }

    public let transport: TerminalTransport

    public init(transport: TerminalTransport) {
        self.transport = transport
    }

    public func start() {
        guard state == .idle else { return }
        transport.onReceive = { [weak self] data in
            guard let self, self.state == .running else { return }
            self.onOutput?(data)
        }
        transport.onClose = { [weak self] _ in
            guard let self, self.state == .running else { return }
            self.state = .disconnected
        }
        state = .running
    }

    public func send(_ data: Data) {
        guard state == .running else { return }
        transport.send(data)
    }

    public func resize(columns: Int, rows: Int) {
        guard state == .running else { return }
        transport.resize(columns: columns, rows: rows)
    }

    public func stop() {
        guard state != .stopped else { return }
        transport.onReceive = nil
        transport.onClose = nil
        transport.close()
        state = .stopped
    }
}
