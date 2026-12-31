import Foundation
import ShinAuth
import XCTest
@testable import ShinPairing

/// The page logic of host_helper_test.dart (the view itself is NR-70) and M37 on the model.
@MainActor
final class HookSetupModelTests: XCTestCase {
    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var counts: [String: Int] = [:]
        private var flowLog: [UnlockFlow?] = []
        func hit(_ key: String) { lock.withLock { counts[key, default: 0] += 1; flowLog.append(UnlockScope.run?.flow) } }
        func count(_ key: String) -> Int { lock.withLock { counts[key, default: 0] } }
        var flows: [UnlockFlow?] { lock.withLock { flowLog } }
        func clear() { lock.withLock { flowLog.removeAll() } }
    }

    func model(_ counter: Counter, prerequisite: Bool = false, initial: HookStatus = HookStatus(.unknown),
               checkResult: HookStatus = HookStatus(.ready, setupSupported: true),
               installResult: Result<HookStatus, HookInstallError> = .success(HookStatus(.ready, setupSupported: true))) -> HookSetupModel {
        HookSetupModel(prerequisite: prerequisite, initialStatus: initial,
                       check: { counter.hit("check"); return checkResult },
                       install: { _ in counter.hit("install"); return try installResult.get() })
    }

    func testFaceIDAuditSetupUpdateAndCheckEachRunAsTheirOwnFlow() async {
        let counter = Counter()
        let setup = model(counter, prerequisite: true, initial: HookStatus(.notDetected))
        XCTAssertEqual(setup.primaryAction, .install)
        setup.requestInstall()
        await setup.confirmInstall()
        XCTAssertEqual(counter.flows, [.setup])
        counter.clear()
        let update = model(counter, initial: HookStatus(.updateAvailable, running: 1, latest: 2, setupSupported: true))
        XCTAssertEqual(update.primaryAction, .update)
        update.requestInstall()
        await update.confirmInstall()
        XCTAssertEqual(counter.flows.first, .update)
        counter.clear()
        await update.retry()
        XCTAssertEqual(counter.flows, [.check])
    }

    func testSuccessfulInstallationWithFailedRecheckKeepsProgressAndReadOnlyRetry() async {
        let counter = Counter()
        let model = self.model(counter, prerequisite: true, initial: HookStatus(.notDetected),
                               installResult: .success(HookStatus(.unknown, failure: .service, diagnostic: "service_status · service_unavailable")))
        model.requestInstall()
        XCTAssertEqual(counter.count("install"), 0, "nothing runs before the confirmation")
        await model.confirmInstall()
        XCTAssertEqual(model.notReadyAfterInstall?.hasPrefix("Installation finished, but Hook is not ready") , true)
        XCTAssertFalse(model.offersContinue)
        XCTAssertEqual(model.primaryAction, .retry, "no second install offer")
        await model.retry()
        XCTAssertEqual(counter.count("install"), 1)
        XCTAssertEqual(counter.count("check"), 1)
        XCTAssertTrue(model.offersContinue)
        XCTAssertNil(model.notReadyAfterInstall)
    }

    func testOfflineIncompatibleHookDoesNotClaimCompatibilityOrOfferContinue() {
        let status = HookStatus(.unknown, running: 100, setupSupported: false, failure: .updateNetwork,
                                diagnostic: "signed_update · transport_unavailable")
        let model = self.model(Counter(), prerequisite: true, initial: status)
        XCTAssertFalse(model.offersContinue)
        XCTAssertEqual(model.caption, "Could not check for updates. Hook compatibility is not confirmed.")
        XCTAssertEqual(model.primaryAction, .retry)
    }

    func testOfflineCatalogPreservesCompatibleCapabilitiesAndPrerequisiteContinue() {
        let status = HookStatus(.unknown, running: 100, setupSupported: true, failure: nil)
        let model = self.model(Counter(), prerequisite: true, initial: status)
        XCTAssertTrue(status.usable)
        XCTAssertTrue(model.offersContinue)
        XCTAssertNil(model.primaryAction)
        XCTAssertEqual(model.caption, "The installed Hook is compatible. You can continue; updates could not be checked.")
    }

    func testPrerequisiteHelperReturnsToCallerWithoutASecondFeatureRoute() {
        let counter = Counter()
        let model = self.model(counter, prerequisite: true, initial: HookStatus(.ready, setupSupported: true))
        XCTAssertTrue(model.offersContinue, "Continue goes back to the caller")
        XCTAssertNil(model.primaryAction)
        XCTAssertEqual(counter.count("check") + counter.count("install"), 0)
        let standalone = self.model(counter, prerequisite: false, initial: HookStatus(.ready, setupSupported: true))
        XCTAssertFalse(standalone.offersContinue)
    }

    func testUnknownStateRetriesReadOnlyExplicitInstallationStaysInDetails() async {
        let counter = Counter()
        let model = self.model(counter, checkResult: HookStatus(.unknown), installResult: .failure(HookInstallError("host_download_failed")))
        XCTAssertEqual(model.primaryAction, .retry)
        XCTAssertFalse(model.detailsOffersInstall)
        await model.retry()
        XCTAssertEqual(counter.count("check"), 1)
        XCTAssertEqual(counter.count("install"), 0)
        model.showDetails()
        XCTAssertTrue(model.detailsOffersInstall)
        model.requestInstall()
        await model.confirmInstall()
        XCTAssertEqual(counter.count("install"), 1)
        XCTAssertEqual(model.errorMessage, "This computer could not download Hook. Check its network and retry.")
        XCTAssertFalse(model.busy)
    }

    func testCancelledConfirmationInstallsNothing() async {
        let counter = Counter()
        let model = self.model(counter, initial: HookStatus(.notDetected))
        model.requestInstall()
        model.cancelInstall()
        await model.confirmInstall()
        XCTAssertEqual(counter.count("install"), 0)
    }

    func testLocalNetworkDeniedInstallErrorMapsToActionableGuidanceWithoutRawCode() {
        let message = HookSetupModel.message(for: HookInstallError("local_network_denied"))
        XCTAssertFalse(message.contains("local_network_denied"))
        XCTAssertEqual(
            message,
            "Local Network access is off\nAllow Shinphony under Settings > Privacy & Security > Local Network."
        )
    }
}
