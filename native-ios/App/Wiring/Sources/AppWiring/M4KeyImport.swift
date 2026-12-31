import Foundation
import ServerUI
import ShinL10n

/// Saving an imported key (NR-99 round 2): it either saves (the sheet closes, the list shows it) or says why not
/// (the sheet stays with the message). Never a silent no-op.
public enum KeyImportSave: Equatable, Sendable {
    case saved
    case failed(String)

    public static var failureMessage: String { L10n.Wiring.keyImportFailed }

    public static func run(_ key: ImportedKey, save: (ImportedKey) async throws -> Void) async -> KeyImportSave {
        do {
            try await save(key)
            return .saved
        } catch {
            return .failed(failureMessage)
        }
    }
}
