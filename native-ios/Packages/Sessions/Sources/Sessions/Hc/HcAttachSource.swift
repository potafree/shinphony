import Foundation

/// `hc attach` over a PTY transport (SP-07; moved here from
/// Core/TerminalTransport.swift in SP-15). The attach command prints a
/// unique detach marker after `hc attach` exits; when the marker appears
/// in the output the user detached from hc while the SSH shell stays
/// connected — state `.detached`, distinct from `.disconnected` (the
/// transport itself ended). Port of the Dart marker/tracker flow in
/// ssh_service.dart.
///
/// Size (SP-15): `hc attach` paints the screen once, at the PTY size it
/// attached with, and does not repaint on a later SIGWINCH (hc 0.1.23).
/// Opened at a size other than the view's grid, its rows wrap and its
/// absolute cursor move lands mid-screen: a stale row with the cursor on
/// it. So the deferred initializer opens the attach only once the grid is
/// known (the first `resize`), and every later grid change reaches the PTY
/// once (a resize to the size the PTY already has is dropped).
///
/// Like the other sources it is not internally synchronized: call it from
/// one queue (the deferred opener's completion must arrive on that queue;
/// the async initializer hops to `delivery`).
public final class HcAttachSource: RemoteTerminalSource {
    /// Opens the attach channel with a PTY of `columns` x `rows`.
    public typealias Opener = (_ columns: Int, _ rows: Int,
                               _ completion: @escaping (Result<TerminalTransport, Error>) -> Void) -> Void
    public typealias AsyncOpener = (_ columns: Int, _ rows: Int) async throws -> TerminalTransport

    public var onOutput: ((Data) -> Void)?
    public var onStateChange: ((SourceState) -> Void)?
    public private(set) var state: SourceState = .idle {
        didSet { onStateChange?(state) }
    }

    /// The attach channel; nil while a deferred attach has not opened yet.
    public private(set) var transport: TerminalTransport?
    public let tracker: HcAttachmentTracker
    /// Why a deferred attach could not open.
    public private(set) var openFailure: Error?

    private let opener: Opener?
    private var grid: (columns: Int, rows: Int)?
    private var openedAt: (columns: Int, rows: Int)?
    /// The size the PTY has: the open size, then each forwarded resize.
    private var ptySize: (columns: Int, rows: Int)?
    private var opening = false
    private var queuedInput: [Data] = []

    /// An attach channel that is already open (its PTY size is the caller's).
    public init(transport: TerminalTransport, detachMarker: String) {
        self.transport = transport
        self.tracker = HcAttachmentTracker(marker: detachMarker)
        self.opener = nil
    }

    /// Defers opening until the grid is known: the first `resize` (before
    /// or after `start`) opens the attach at that size.
    public init(detachMarker: String, open: @escaping Opener) {
        self.tracker = HcAttachmentTracker(marker: detachMarker)
        self.opener = open
    }

    /// Deferred, with an async opener (production: `session.exec` with a
    /// PTY request); the result is delivered on `delivery`, the queue the
    /// caller uses for this source.
    public convenience init(detachMarker: String, delivery: DispatchQueue = .main, open: @escaping AsyncOpener) {
        self.init(detachMarker: detachMarker) { columns, rows, completion in
            Task {
                let result: Result<TerminalTransport, Error>
                do {
                    result = .success(try await open(columns, rows))
                } catch {
                    result = .failure(error)
                }
                delivery.async { completion(result) }
            }
        }
    }

    /// `\x1b]9;shinphony-hc-detached=<base64url>\x07` over 24 random bytes,
    /// matching the Dart marker shape. `randomBytes` is injectable for tests.
    public static func makeDetachMarker(randomBytes: () -> [UInt8]) -> String {
        var encoded = Data(randomBytes()).base64EncodedString()
        encoded = encoded.replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .trimmingCharacters(in: CharacterSet(charactersIn: "="))
        return "\u{1b}]9;shinphony-hc-detached=\(encoded)\u{07}"
    }

    public func start() {
        guard state == .idle else { return }
        state = .running
        if let transport {
            wire(transport)
        } else {
            openIfReady()
        }
    }

    public func send(_ data: Data) {
        guard state == .running || state == .detached else { return }
        guard let transport else {
            queuedInput.append(data)
            return
        }
        transport.send(data)
    }

    /// The view's grid. Opens a deferred attach at the first one; after
    /// that, forwards to the PTY (hc passes it on to the core terminal).
    public func resize(columns: Int, rows: Int) {
        let next = (columns: max(columns, 1), rows: max(rows, 1))
        grid = next
        if let transport {
            guard state == .running || state == .detached else { return }
            if let ptySize, ptySize == next { return }
            ptySize = next
            transport.resize(columns: next.columns, rows: next.rows)
        } else {
            openIfReady()
        }
    }

    public func stop() {
        guard state != .stopped else { return }
        queuedInput.removeAll()
        if let transport {
            transport.onReceive = nil
            transport.onClose = nil
            transport.close()
        }
        state = .stopped
    }

    private func openIfReady() {
        guard let opener, !opening, transport == nil, state == .running, let size = grid else { return }
        opening = true
        openedAt = size
        opener(size.columns, size.rows) { [weak self] result in
            self?.opened(result)
        }
    }

    private func opened(_ result: Result<TerminalTransport, Error>) {
        opening = false
        switch result {
        case .failure(let error):
            guard state == .running else { return }
            openFailure = error
            queuedInput.removeAll()
            state = .disconnected
        case .success(let channel):
            guard state == .running else {
                channel.close()
                return
            }
            transport = channel
            ptySize = openedAt
            wire(channel)
            if let grid, let openedAt, grid != openedAt {
                ptySize = grid
                channel.resize(columns: grid.columns, rows: grid.rows)
            }
            let input = queuedInput
            queuedInput.removeAll()
            input.forEach { channel.send($0) }
        }
    }

    private func wire(_ transport: TerminalTransport) {
        transport.onReceive = { [weak self] data in
            guard let self else { return }
            guard self.state == .running || self.state == .detached else { return }
            self.tracker.observe(data)
            self.onOutput?(data)
            if self.state == .running, !self.tracker.active {
                self.state = .detached
            }
        }
        transport.onClose = { [weak self] _ in
            guard let self else { return }
            if self.state == .running {
                self.state = self.tracker.active ? .disconnected : .detached
            }
        }
    }
}
