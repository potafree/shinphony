import Foundation
import ShinStore

/// The app's two Keychain access groups, read from Info.plist's `ShinphonyKeychainAccessGroup` (the group the
/// notification extension and the widget share) so a `.shared` item is written where they read it. A build whose
/// value is still unstamped `$(…)` builds no groups, and the existing `appDefault` items are unaffected.
public enum AppKeychain {
    public static func groups(info: [String: Any]) -> KeychainAccessGroups? {
        KeychainAccessGroups.sharedGroup(fromInfo: info).flatMap(KeychainAccessGroups.init(sharedGroup:))
    }

    public static func groups(_ bundle: Bundle = .main) -> KeychainAccessGroups? {
        groups(info: bundle.infoDictionary ?? [:])
    }
}
