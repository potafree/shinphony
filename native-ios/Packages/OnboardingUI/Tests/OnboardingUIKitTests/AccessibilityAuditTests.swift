#if canImport(UIKit)
import Foundation
import HostRender
import ShinDesign
import ShinModels
import ShinPairing
import UIKit
import XCTest
@testable import OnboardingUI

@MainActor
final class AccessibilityAuditTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_795_000_000)
    private let candidate = PairingCandidate(
        name: "Studio with a longer computer name", username: "yuki", address: "studio.local", port: 22,
        pins: ["SHA256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"], sasCode: "749286")
    private let connected = ConnectedComputer(
        id: "saved-1", name: "Studio", username: "yuki", address: "studio.local", port: 22)

    private func assertClean(_ reports: [AccessibilityAuditReport], file: StaticString = #filePath, line: UInt = #line) {
        for report in reports where !report.isClean {
            XCTFail(report.detail(), file: file, line: line)
        }
    }

    private func model(computers: Int, prefs: MemoryOnboardingPrefs = MemoryOnboardingPrefs(),
                       store: TrialCommerceState? = nil, aha: Bool = false) -> OnboardingStartModel {
        let now = self.now
        let commerce = store ?? TrialCommerceState(
            purchasesEnabled: true, hasPro: false, legacyUser: false,
            trialAvailable: true, trialEndsAt: nil)
        let m = OnboardingStartModel(prefs: prefs, computers: computers, clock: { now }, commerce: { commerce })
        m.moments.markLaunch(now.addingTimeInterval(-60))
        if aha { m.aha() } else { m.refresh() }
        return m
    }

    func testStartAndPairingScreensHaveNoAX3OrAX5Violations() {
        assertClean(AccessibilityAudit.matrix("onboarding-empty-home") {
            OnboardingStartViewController(theme: .appDark, model: self.model(computers: 0), callbacks: .init())
        })
        assertClean(AccessibilityAudit.matrix("onboarding-getting-started") {
            let prefs = MemoryOnboardingPrefs(["gettingStarted.done.connect": true])
            return OnboardingStartViewController(
                theme: .appDark, model: self.model(computers: 1, prefs: prefs), callbacks: .init())
        })
        assertClean(AccessibilityAudit.matrix("onboarding-trial-offer") {
            let prefs = MemoryOnboardingPrefs(["gettingStarted.done.connect": true])
            return OnboardingStartViewController(
                theme: .appDark, model: self.model(computers: 1, prefs: prefs, aha: true), callbacks: .init())
        })
        assertClean(AccessibilityAudit.matrix("onboarding-connected-sheet") {
            ConnectedSheetViewController(
                theme: .appDark, primary: .turnOnNotifications, liveActivities: true, onClose: { _ in })
        })
        assertClean(AccessibilityAudit.matrix("onboarding-ssh-import") {
            OpenSshImportViewController(theme: .appDark, existing: [], onImport: { _ in }, onCancel: {})
        })

        let flowModel = PairingFlowModel()
        assertClean(AccessibilityAudit.matrix("onboarding-pair-install") {
            PairingInstallViewController(theme: .appDark, model: flowModel, onNext: {})
        })
        assertClean(AccessibilityAudit.matrix("onboarding-pair-scan") {
            PairingScanViewController(
                theme: .appDark, model: PairingFlowModel(), onResult: { _ in },
                onOpenSettings: {}, onPickImage: {}, onSubmitLink: { _ in })
        })
        assertClean(AccessibilityAudit.matrix("onboarding-pair-paste") {
            PairingPastePickViewController(
                theme: .appDark, model: PairingFlowModel(), onSubmit: { _ in }, onPickImage: {})
        })
        assertClean(AccessibilityAudit.matrix("onboarding-pair-confirm") {
            PairingConfirmViewController(
                theme: .appDark, model: PairingFlowModel(), candidate: self.candidate,
                onConfirm: { _ in }, onSaveLater: {})
        })
        assertClean(AccessibilityAudit.matrix("onboarding-pair-connected") {
            PairingConnectedViewController(
                theme: .appDark, model: PairingFlowModel(), connected: self.connected,
                onDone: {}, onNotifications: {})
        })
        assertClean(AccessibilityAudit.matrix("onboarding-pair-notifications") {
            PairingNotificationHandoffViewController(
                theme: .appDark, model: PairingFlowModel(), onOpenSettings: {})
        })
    }
}
#endif
