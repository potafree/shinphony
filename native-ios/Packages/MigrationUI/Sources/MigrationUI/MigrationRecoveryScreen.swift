import Foundation
import ShinL10n
#if canImport(UIKit)
import UIKit
#endif

/// The copy of the "Could not read" recovery screens (data_migration.md §5.3).
@MainActor
public enum MigrationRecoveryScreen {
    public static var unreadableTitle: String { L10n.Migration.unreadableTitle }
    public static var unreadableMessage: String { L10n.Migration.unreadableMessage }
    public static var unreadableDetail: String {
        unreadableDetail(deviceName: defaultDeviceName)
    }

    public static func unreadableDetail(deviceName: String) -> String {
        L10n.Migration.unreadableDetail(deviceName)
    }

    public static var defaultDeviceName: String {
        #if canImport(UIKit)
        return deviceName(for: UIDevice.current.userInterfaceIdiom)
        #else
        return "device"
        #endif
    }

    #if canImport(UIKit)
    public static func deviceName(for idiom: UIUserInterfaceIdiom) -> String {
        switch idiom {
        case .pad: return "iPad"
        case .phone: return "iPhone"
        default: return UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone"
        }
    }
    #endif

    public static var sendDiagnosticsTitle: String { L10n.Migration.sendDiagnostics }
    public static var addComputerTitle: String { L10n.Migration.addAComputer }
    public static var recoveryListTitle: String { L10n.Migration.recoveryListTitle }
    public static var recoveryListSubtitle: String { L10n.Migration.recoveryListSubtitle }
}
