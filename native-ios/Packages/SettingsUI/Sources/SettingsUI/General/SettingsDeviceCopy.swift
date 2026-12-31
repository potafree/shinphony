import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Idiom-aware device noun ("iPad" vs "iPhone") for SettingsUI copy (P1-1).
enum SettingsDeviceCopy {
    static var currentDeviceName: String {
        #if canImport(UIKit)
        if Thread.isMainThread {
            return MainActor.assumeIsolated { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }
        }
        #if targetEnvironment(simulator)
        if let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return model.hasPrefix("iPad") ? "iPad" : "iPhone"
        }
        #endif
        var size = 0
        if sysctlbyname("hw.machine", nil, &size, nil, 0) == 0, size > 0 {
            var machine = [CChar](repeating: 0, count: size)
            if sysctlbyname("hw.machine", &machine, &size, nil, 0) == 0 {
                let bytes = machine.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                return String(decoding: bytes, as: UTF8.self).hasPrefix("iPad") ? "iPad" : "iPhone"
            }
        }
        return "iPhone"
        #else
        return "iPhone"
        #endif
    }

    #if canImport(UIKit)
    @MainActor
    static func deviceName(for traits: UITraitCollection) -> String {
        switch traits.userInterfaceIdiom {
        case .pad: return "iPad"
        case .phone: return "iPhone"
        default: return currentDeviceName
        }
    }
    #endif
}
