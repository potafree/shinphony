import Foundation
import ShinL10n
import ShinPairing

/// One page of the pairing flow. Each step is a page in the navigation stack (native push/pop).
public enum PairingStep: String, CaseIterable, Equatable, Sendable {
    case install
    case scan
    case pastePick
    case confirm
    case connected
    case notificationHandoff
}

/// How the invitation arrived: scan, paste, picked image, or a `shinphony://ssh-pair` link.
public enum PairingEntryKind: Equatable, Sendable {
    case scan
    case paste
    case image
    case link
}

/// What the camera can do, decided by the host (DataScanner support + authorization) before the page shows.
public enum PairingScanAvailability: Equatable, Sendable {
    case available
    case denied
    case unavailable
}

/// The verified computer under review, from the pairing service (the hello's host details).
public struct PairingCandidate: Equatable, Sendable {
    public let name: String
    public let username: String
    public let address: String
    public let port: Int
    public let pins: [String]
    /// The six-digit code both screens show, when the flow has reached the key step.
    public let sasCode: String?

    public init(name: String, username: String, address: String, port: Int, pins: [String], sasCode: String? = nil) {
        self.name = name
        self.username = username
        self.address = address
        self.port = port
        self.pins = pins
        self.sasCode = sasCode
    }

    /// The first pinned host fingerprint shown on the confirm page.
    public var fingerprint: String { pins.first ?? "" }

    /// `749286` grouped for reading aloud as `749 286`.
    public var groupedSasCode: String? {
        guard let sasCode else { return nil }
        var groups: [String] = []
        var index = sasCode.startIndex
        while index < sasCode.endIndex {
            let end = sasCode.index(index, offsetBy: 3, limitedBy: sasCode.endIndex) ?? sasCode.endIndex
            groups.append(String(sasCode[index..<end]))
            index = end
        }
        return groups.joined(separator: " ")
    }
}

/// The computer the service saved and verified.
public struct ConnectedComputer: Equatable, Sendable {
    public let id: String
    public let name: String
    public let username: String
    public let address: String
    public let port: Int

    public init(id: String, name: String, username: String, address: String, port: Int) {
        self.id = id
        self.name = name
        self.username = username
        self.address = address
        self.port = port
    }

    public var summary: String { "\(username)@\(address):\(port)" }
}

/// The values the confirm page hands back to the pairing service.
public struct PairingReviewValues: Equatable, Sendable {
    public let name: String
    public let username: String
    public let address: String
    public let port: Int

    public init(name: String, username: String, address: String, port: Int) {
        self.name = name
        self.username = username
        self.address = address
        self.port = port
    }
}

/// The install-page validation messages (the pairing review, ported from the Dart page state).
public enum PairingReviewValidator {
    public static func nameProblem(_ value: String) -> String? {
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 80 else { return L10n.Onboarding.validationName }
        return nil
    }

    public static func addressProblem(_ value: String) -> String? {
        let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if address.isEmpty { return L10n.Onboarding.validationEnterAddress }
        if address.count > 253 { return L10n.Onboarding.validationAddressLength }
        if address.range(of: "[ /@]", options: .regularExpression) != nil { return L10n.Onboarding.validationAddressChars }
        return nil
    }

    public static func portProblem(_ value: String) -> String? {
        guard let port = Int(value.trimmingCharacters(in: .whitespacesAndNewlines)), (1...65535).contains(port) else {
            return L10n.Onboarding.validationPort
        }
        return nil
    }

    /// Only asked once the User is a field (a failed login check); a read-only user has no problem.
    public static func userProblem(_ value: String) -> String? {
        PairingUser.problem(value)?.message
    }
}

/// The pairing flow's state machine: which page is showing, what the service found, and the last error.
/// Pure state (the Dart page's state part); the view controllers render it and the flow controller moves it.
public final class PairingFlowModel {
    /// The one-line setup for macOS/Linux, served by shinphony.app. Copy only: the app never downloads or executes it.
    public static let posixInstallCommand = "curl -fsSL https://shinphony.app/pair | sh"
    /// The same setup for Windows PowerShell. Nothing executable passes through the app.
    public static let windowsInstallCommand = "irm https://shinphony.app/pair.ps1 | iex"

    public private(set) var step: PairingStep = .install
    public private(set) var history: [PairingStep] = []
    public private(set) var candidate: PairingCandidate?
    public private(set) var connected: ConnectedComputer?
    public private(set) var entryKind: PairingEntryKind?
    public private(set) var errorMessage: String?
    public private(set) var errorDiagnostic: PairingDiagnostic?
    /// Set only for a reachability failure, the one case "Save and verify later" is offered for.
    public private(set) var canSaveLater = false
    /// The User becomes a field once the login check failed, so a wrong user can be fixed and retried.
    public var userEditable = false

    /// Which one-line command the install page shows. It starts on the platform the computer likely runs:
    /// Windows only when the host says so; phones default to POSIX.
    public var windowsCommand: Bool
    public var scanAvailability: PairingScanAvailability = .available
    /// The Hook asked for notification setup while pairing (`pair-intent-<id>.json`): the connected page's
    /// button would be a duplicate, so it is dropped and setup starts by itself (wired by NR-99).
    public let pairNotificationRequested: Bool
    public private(set) var notificationsStarted = false
    public var isBusy = false

    public init(startsWithWindowsCommand: Bool = false, pairNotificationRequested: Bool = false) {
        windowsCommand = startsWithWindowsCommand
        self.pairNotificationRequested = pairNotificationRequested
    }

    public var installCommand: String {
        windowsCommand ? Self.windowsInstallCommand : Self.posixInstallCommand
    }

    /// The connected page's notification button: present unless the Hook already asked, or setup already started.
    public var showsNotificationButton: Bool {
        !pairNotificationRequested && !notificationsStarted
    }

    private func push(_ next: PairingStep) -> Bool {
        history.append(step)
        step = next
        return true
    }

    @discardableResult
    public func goToScan() -> Bool {
        guard step == .install else { return false }
        return push(.scan)
    }

    @discardableResult
    public func goToPastePick() -> Bool {
        guard step == .install || step == .scan else { return false }
        return push(.pastePick)
    }

    /// An invitation arrived (scan, paste, image or link): the verified host is under review.
    @discardableResult
    public func begin(candidate: PairingCandidate, entry: PairingEntryKind) -> Bool {
        guard step == .scan || step == .pastePick else { return false }
        self.candidate = candidate
        entryKind = entry
        errorMessage = nil
        errorDiagnostic = nil
        canSaveLater = false
        userEditable = false
        return push(.confirm)
    }

    /// The key login was verified and the computer saved.
    @discardableResult
    public func succeed(_ computer: ConnectedComputer) -> Bool {
        guard step == .confirm else { return false }
        connected = computer
        errorMessage = nil
        errorDiagnostic = nil
        canSaveLater = false
        return push(.connected)
    }

    /// Saved for later (a reachability failure): the reviewed computer is kept, marked unfinished.
    @discardableResult
    public func saveLater(_ computer: ConnectedComputer) -> Bool {
        guard step == .confirm, canSaveLater else { return false }
        connected = computer
        savedLater = true
        return push(.connected)
    }

    public private(set) var savedLater = false

    @discardableResult
    public func openNotificationSettings() -> Bool {
        guard step == .connected else { return false }
        return push(.notificationHandoff)
    }

    /// M32: notification settings shared as a prerequisite step return to the original flow (connected),
    /// never to the flow's root.
    @discardableResult
    public func returnFromNotificationSettings() -> Bool {
        guard step == .notificationHandoff else { return false }
        step = .connected
        while history.last == .notificationHandoff || history.last == .connected {
            history.removeLast()
        }
        return true
    }

    public func markNotificationsStarted() {
        notificationsStarted = true
    }

    /// A failure keeps the current page and its fallbacks; only a reachability failure offers Save for later.
    public func fail(message: String, diagnostic: PairingDiagnostic? = nil, canSaveLater: Bool = false) {
        errorMessage = message
        errorDiagnostic = diagnostic
        self.canSaveLater = canSaveLater
        if canSaveLater { userEditable = true }
    }

    public func clearError() {
        errorMessage = nil
        errorDiagnostic = nil
        canSaveLater = false
    }

    /// Updates the current candidate with the six-digit SAS code while preserving all reviewed details.
    public func updateSasCode(_ sasCode: String) {
        guard let candidate else { return }
        self.candidate = PairingCandidate(
            name: candidate.name,
            username: candidate.username,
            address: candidate.address,
            port: candidate.port,
            pins: candidate.pins,
            sasCode: sasCode)
    }

    /// Back one page in the navigation stack. False at the install page (nothing to pop to).
    @discardableResult
    public func back() -> Bool {
        guard let previous = history.popLast() else { return false }
        step = previous
        return true
    }
}
