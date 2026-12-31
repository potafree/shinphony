import Foundation
import Network
import ShinL10n

/// Engine C quality presets selectable per server.
public enum ScreenQualityPreset: Int, CaseIterable, Sendable, Equatable {
    case auto = 0
    case best = 1
    case dataSaver = 2

    public var label: String {
        switch self {
        case .auto: L10n.Screen.qualityAuto
        case .best: L10n.Screen.qualityBest
        case .dataSaver: L10n.Screen.qualityDataSaver
        }
    }
}

/// User-facing toolbar quality choices mapping onto Engine C presets, resolution ceilings, and bitrate caps.
public enum ScreenQualityChoice: String, CaseIterable, Sendable, Equatable {
    case auto
    case sharp
    case balanced
    case dataSaver

    public var label: String {
        switch self {
        case .auto: L10n.Screen.qualityAuto
        case .sharp: L10n.Screen.qualitySharp
        case .balanced: L10n.Screen.qualityBalanced
        case .dataSaver: L10n.Screen.qualityDataSaver
        }
    }

    public func resolveLimits(
        network: ScreenNetworkPath = .unconstrained,
        maxScreenSidePixels: Int
    ) -> ScreenQualityLimits {
        switch self {
        case .auto:
            ScreenQualityLimits.resolve(
                preset: .auto,
                resolution: .auto,
                network: network,
                maxScreenSidePixels: maxScreenSidePixels,
                maxMbps: nil
            )
        case .sharp:
            ScreenQualityLimits.resolve(
                preset: .best,
                resolution: .native,
                network: network,
                maxScreenSidePixels: maxScreenSidePixels,
                maxMbps: nil
            )
        case .balanced:
            ScreenQualityLimits.resolve(
                preset: .best,
                resolution: .p1080,
                network: network,
                maxScreenSidePixels: maxScreenSidePixels,
                maxMbps: 6
            )
        case .dataSaver:
            ScreenQualityLimits.resolve(
                preset: .dataSaver,
                resolution: .p720,
                network: network,
                maxScreenSidePixels: maxScreenSidePixels,
                maxMbps: nil
            )
        }
    }
}

/// Resolution ceiling choices for a remote screen session.
public enum ScreenResolutionPreset: String, CaseIterable, Sendable, Equatable {
    case auto
    case p720
    case p1080
    case native

    public var label: String {
        switch self {
        case .auto: L10n.Screen.qualityAuto
        case .p720: "720p"
        case .p1080: "1080p"
        case .native: L10n.Screen.qualityMacNative
        }
    }
}

/// Snapshot of the device network path relevant to remote screen quality adaptation.
public struct ScreenNetworkPath: Sendable, Equatable {
    public var isExpensive: Bool
    public var isConstrained: Bool
    public var isSatisfied: Bool
    /// The interfaces the path runs over (e.g. `en0` or `pdp_ip0`), so a Wi-Fi ↔ cellular roam is seen even when
    /// both are unconstrained (#939: UDP re-probes on the new route).
    public var routeSignature: String

    public init(isExpensive: Bool = false, isConstrained: Bool = false, isSatisfied: Bool = true,
                routeSignature: String = "") {
        self.isExpensive = isExpensive
        self.isConstrained = isConstrained
        self.isSatisfied = isSatisfied
        self.routeSignature = routeSignature
    }

    /// True on cellular/personal hotspot (`isExpensive`) or Low Data Mode (`isConstrained`).
    public var usesDataSaverInAuto: Bool {
        isExpensive || isConstrained
    }

    public static let unconstrained = ScreenNetworkPath(isExpensive: false, isConstrained: false, isSatisfied: true)
}

/// Concrete encoder limits sent to `ScreenHostClientSession.sendSettings`.
public struct ScreenQualityLimits: Sendable, Equatable {
    public static let dataSaverMaxLongSide = 1280

    public var effectivePreset: ScreenQualityPreset
    public var maxBitsPerSecond: Int
    public var maxFps: Int
    public var maxWidth: Int
    public var maxHeight: Int

    public init(
        effectivePreset: ScreenQualityPreset,
        maxBitsPerSecond: Int,
        maxFps: Int,
        maxWidth: Int,
        maxHeight: Int
    ) {
        self.effectivePreset = effectivePreset
        self.maxBitsPerSecond = maxBitsPerSecond
        self.maxFps = maxFps
        self.maxWidth = maxWidth
        self.maxHeight = maxHeight
    }

    /// Resolves effective bitrate, frame rate, and pixel dimension limits from user choices and live network path.
    public static func resolve(
        preset: ScreenQualityPreset,
        resolution: ScreenResolutionPreset = .auto,
        network: ScreenNetworkPath = .unconstrained,
        maxScreenSidePixels: Int,
        maxMbps: Int? = nil
    ) -> ScreenQualityLimits {
        let effective: ScreenQualityPreset = (preset == .auto && network.usesDataSaverInAuto)
            ? .dataSaver
            : preset

        let (baseBps, fps): (Int, Int) = switch effective {
        case .auto: (6_000_000, 60)
        case .best: (12_000_000, 60)
        case .dataSaver: (1_000_000, 15)
        }

        var side: Int = switch resolution {
        case .auto: max(0, maxScreenSidePixels)
        case .p720: 1280
        case .p1080: 1920
        case .native: 0
        }

        if effective == .dataSaver {
            side = (side == 0) ? dataSaverMaxLongSide : min(side, dataSaverMaxLongSide)
        }

        let cappedBps: Int
        if let maxMbps, maxMbps > 0 {
            cappedBps = min(baseBps, maxMbps * 1_000_000)
        } else {
            cappedBps = baseBps
        }

        return ScreenQualityLimits(
            effectivePreset: effective,
            maxBitsPerSecond: cappedBps,
            maxFps: fps,
            maxWidth: side,
            maxHeight: side
        )
    }
}

/// Observable network path monitor used by `ScreenSessionController` for Auto quality adaptation.
public protocol ScreenNetworkMonitoring: AnyObject, Sendable {
    var currentPath: ScreenNetworkPath { get }
    func start(onChange: @escaping @Sendable (ScreenNetworkPath) -> Void)
    func stop()
}

/// System `NWPathMonitor` adapter reporting cellular/expensive and Low Data Mode changes.
public final class NWPathScreenNetworkMonitor: ScreenNetworkMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "shinphony.screenui.network", qos: .utility)
    private var monitor: NWPathMonitor?
    private var latestPath: ScreenNetworkPath = .unconstrained
    private var running = false

    public init() {}

    public var isRunning: Bool {
        lock.withLock { running }
    }

    public var currentPath: ScreenNetworkPath {
        lock.withLock { latestPath }
    }

    public func start(onChange: @escaping @Sendable (ScreenNetworkPath) -> Void) {
        let newMonitor = NWPathMonitor()
        let previous: NWPathMonitor? = lock.withLock {
            let old = monitor
            monitor = newMonitor
            running = true
            return old
        }
        previous?.pathUpdateHandler = nil
        previous?.cancel()

        newMonitor.pathUpdateHandler = { [weak self] nwPath in
            let snapshot = Self.mapPath(nwPath)
            guard let self else { return }
            let shouldDeliver: Bool = self.lock.withLock {
                guard self.monitor === newMonitor, self.running else { return false }
                self.latestPath = snapshot
                return true
            }
            if shouldDeliver {
                onChange(snapshot)
            }
        }
        newMonitor.start(queue: queue)
        let initial = Self.mapPath(newMonitor.currentPath)
        lock.withLock {
            if monitor === newMonitor {
                latestPath = initial
            }
        }
        onChange(initial)
    }

    public func stop() {
        let active: NWPathMonitor? = lock.withLock {
            running = false
            let current = monitor
            monitor = nil
            return current
        }
        active?.pathUpdateHandler = nil
        active?.cancel()
    }

    deinit {
        stop()
    }

    private static func mapPath(_ path: NWPath) -> ScreenNetworkPath {
        ScreenNetworkPath(
            isExpensive: path.isExpensive || path.usesInterfaceType(.cellular),
            isConstrained: path.isConstrained,
            isSatisfied: path.status == .satisfied,
            routeSignature: path.availableInterfaces.map(\.name).joined(separator: ",")
                + (path.gateways.isEmpty ? "" : "|" + path.gateways.map { "\($0)" }.joined(separator: ","))
        )
    }
}

/// Deterministic network path monitor for tests.
public final class ManualScreenNetworkMonitor: ScreenNetworkMonitoring, @unchecked Sendable {
    private let lock = NSLock()
    private var path: ScreenNetworkPath
    private var handler: (@Sendable (ScreenNetworkPath) -> Void)?

    public init(initialPath: ScreenNetworkPath = .unconstrained) {
        self.path = initialPath
    }

    public var currentPath: ScreenNetworkPath {
        lock.withLock { path }
    }

    public func start(onChange: @escaping @Sendable (ScreenNetworkPath) -> Void) {
        let current: ScreenNetworkPath = lock.withLock {
            handler = onChange
            return path
        }
        onChange(current)
    }

    public func stop() {
        lock.withLock {
            handler = nil
        }
    }

    public func update(_ newPath: ScreenNetworkPath) {
        let callback: (@Sendable (ScreenNetworkPath) -> Void)? = lock.withLock {
            path = newPath
            return handler
        }
        callback?(newPath)
    }
}
