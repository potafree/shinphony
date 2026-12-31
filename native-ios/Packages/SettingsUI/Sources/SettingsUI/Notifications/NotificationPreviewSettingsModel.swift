import Foundation
import ShinL10n
import ShinModels
import ShinStore

/// The notification preview level the Notification Service Extension reads
/// (Dart `NotificationPreview`: full / title / none). The stored string is the
/// shared-Keychain value; never rename a case.
public enum NotificationPreviewLevel: String, Equatable, Sendable, CaseIterable {
    case full
    case title
    case none

    public var label: String {
        switch self {
        case .full: return L10n.Settings.previewFull
        case .title: return L10n.Settings.previewTitle
        case .none: return L10n.Common.none
        }
    }

    public var detail: String {
        switch self {
        case .full: return L10n.Settings.previewFullDetail
        case .title: return L10n.Settings.previewTitleDetail
        case .none: return L10n.Settings.previewNoneDetail
        }
    }

    public var storageValue: String { rawValue }
}

/// Where the preview level lives. Production is the shared Keychain record the
/// notification extension reads; tests use an in-memory keychain.
public protocol NotificationPreviewPersisting: Sendable {
    func loadNotificationPreview() async -> NotificationPreviewLevel?
    func saveNotificationPreview(_ level: NotificationPreviewLevel) async
}

/// K12 `preview` through the shared Keychain. A missing or unreadable record
/// reads as `nil` (the caller falls back to Full); writes keep the shared group.
public actor KeychainNotificationPreviewStore: NotificationPreviewPersisting {
    private let store: KeychainStore

    public init(store: KeychainStore) {
        self.store = store
    }

    public func loadNotificationPreview() async -> NotificationPreviewLevel? {
        guard let read = try? await store.read(KeychainKeys.notifyPreview),
              case let .ok(record) = read else { return nil }
        return NotificationPreviewLevel(rawValue: record.level)
    }

    public func saveNotificationPreview(_ level: NotificationPreviewLevel) async {
        guard let record = NotifyPreviewRecord(jsonObject: ["level": .string(level.rawValue)]) else { return }
        try? await store.write(record, to: KeychainKeys.notifyPreview)
    }
}

/// Holds the notification preview level, persists every actual change and tells
/// observers once per change. An absent record reads as Full.
@MainActor
public final class NotificationPreviewSettingsModel {
    public private(set) var current: NotificationPreviewLevel = .full

    private let store: any NotificationPreviewPersisting
    private var observers: [(NotificationPreviewLevel) -> Void] = []
    private var persistTask: Task<Void, Never>?

    public init(store: any NotificationPreviewPersisting) {
        self.store = store
    }

    public func load() async {
        if let loaded = await store.loadNotificationPreview() { current = loaded }
        observers.forEach { $0(current) }
    }

    public func observe(_ observer: @escaping (NotificationPreviewLevel) -> Void) {
        observers.append(observer)
    }

    @discardableResult
    public func select(_ level: NotificationPreviewLevel) -> Bool {
        guard level != current else { return false }
        current = level
        observers.forEach { $0(level) }
        let store = self.store
        let previous = persistTask
        persistTask = Task {
            await previous?.value
            await store.saveNotificationPreview(level)
        }
        return true
    }

    public var summary: String { current.label }

    public func flush() async {
        await persistTask?.value
    }
}
