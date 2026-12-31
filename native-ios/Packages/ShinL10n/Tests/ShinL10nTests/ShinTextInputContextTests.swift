import XCTest
@testable import ShinL10n

/// #906 §2.2: six stable role-based keyboard memory buckets; never per-tab UUIDs.
final class ShinTextInputContextTests: XCTestCase {
    func testSixStablePairwiseDistinctIdentifiers() {
        XCTAssertEqual(ShinTextInputContext.allCases.count, 6)
        XCTAssertEqual(Set(ShinTextInputContext.allCases.map(\.rawValue)).count, 6)
        XCTAssertEqual(ShinTextInputContext.terminalShell.rawValue, "net.potafree.shinphony.input.terminal")
        XCTAssertEqual(ShinTextInputContext.agentPrompt.rawValue, "net.potafree.shinphony.input.prompt")
        XCTAssertEqual(ShinTextInputContext.remoteScreen.rawValue, "net.potafree.shinphony.input.remote-screen")
        XCTAssertEqual(ShinTextInputContext.searchAndNaming.rawValue, "net.potafree.shinphony.input.general")
        XCTAssertEqual(ShinTextInputContext.technicalIdentifier.rawValue, "net.potafree.shinphony.input.ascii")
        XCTAssertEqual(ShinTextInputContext.codeEditor.rawValue, "net.potafree.shinphony.input.code")
        for context in ShinTextInputContext.allCases {
            XCTAssertTrue(context.rawValue.hasPrefix("net.potafree.shinphony.input."))
            XCTAssertNil(UUID(uuidString: String(context.rawValue.split(separator: ".").last ?? "")))
        }
    }
}
