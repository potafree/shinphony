import Foundation

/// U24 stores the quality as preset / resolution / Mbps; the toolbar picks one `ScreenQualityChoice`.
extension ScreenControlSettings {
    /// The preset / resolution / Mbps each toolbar choice stands for (as `ScreenSessionController.setQualityChoice`).
    static func qualityFields(
        for choice: ScreenQualityChoice
    ) -> (preset: ScreenQualityPreset, resolution: ScreenResolutionPreset, maxMbps: Int?) {
        switch choice {
        case .auto: (.auto, .auto, nil)
        case .sharp: (.best, .native, nil)
        case .balanced: (.best, .p1080, 6)
        case .dataSaver: (.dataSaver, .p720, nil)
        }
    }

    /// The toolbar choice these settings describe; settings stored by an older layout map to the closest one.
    public var qualityChoice: ScreenQualityChoice {
        get {
            if let exact = ScreenQualityChoice.allCases.first(where: {
                let fields = Self.qualityFields(for: $0)
                return fields.preset == preset && fields.resolution == resolution && fields.maxMbps == maxMbps
            }) {
                return exact
            }
            switch (preset, resolution) {
            case (.dataSaver, _): return .dataSaver
            case (.best, .native): return .sharp
            case (.best, _): return .balanced
            default: return .auto
            }
        }
        set {
            let fields = Self.qualityFields(for: newValue)
            preset = fields.preset
            resolution = fields.resolution
            maxMbps = fields.maxMbps
        }
    }

    /// Applies the stored quality and the UDP Acceleration choice to a session (input mode, pointer size and dock
    /// belong to the view).
    @MainActor
    public func applyQuality(to controller: ScreenSessionController) {
        controller.setUDPAccelerationEnabled(udpAcceleration)
        let choice = qualityChoice
        let fields = Self.qualityFields(for: choice)
        if fields.preset == preset && fields.resolution == resolution && fields.maxMbps == maxMbps {
            controller.setQualityChoice(choice)
        } else {
            controller.setQuality(preset: preset, resolution: resolution, maxMbps: maxMbps)
        }
    }
}
