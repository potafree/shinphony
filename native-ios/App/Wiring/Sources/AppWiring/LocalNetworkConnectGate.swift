import ServerUI
import ShinL10n
import ShinPlatform

/// Before a connect to a computer on the local network, the Local Network permission is probed (NR-29). A denied
/// permission never connects: the failure page says where to allow it. A probe only answers granted when something
/// on the network advertises `_shinphony._tcp`, so a granted app usually waits out the 3 s timeout: once an answer is
/// not denied, later connects of this launch skip the probe. Denied is asked again (Settings may have changed).
public actor LocalNetworkConnectGate {
    private let prober: any LocalNetworkProbing
    private var settled = false

    public init(prober: any LocalNetworkProbing) {
        self.prober = prober
    }

    /// Runs `connect` unless the probe for `host` says denied; then the answer is the page to show.
    public func connect(host: String, _ connect: @Sendable () async -> Void) async -> ConnectionFailureModel? {
        if !settled, isLocalNetworkHost(host) {
            let permission = await prober.probeIfNeeded(host: host)
            if let explanation = permission.deniedSettingsExplanation {
                return Self.deniedPage(explanation)
            }
            if permission != .notDetermined { settled = true }
        }
        await connect()
        return nil
    }

    public static nonisolated func deniedPage(_ explanation: String) -> ConnectionFailureModel {
        var summary = SafeDiagnosticSummary()
        summary.recordEvent(area: "localNetwork", state: "denied")
        return ConnectionFailureModel(
            title: L10n.Wiring.localNetworkOff,
            explanation: explanation,
            nextStep: L10n.Wiring.localNetworkNextStep,
            hopLabel: L10n.Wiring.thisDevice,
            failureClass: .onThisDevice,
            code: "local_network_denied",
            isLocal: true,
            offersRetry: true,
            diagnosticsSummary: summary.summary(platform: "iOS", buildMode: "app"))
    }
}
