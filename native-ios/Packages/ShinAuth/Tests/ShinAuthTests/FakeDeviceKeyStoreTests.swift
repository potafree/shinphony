import CryptoKit
import Foundation
import ShinAuth
import ShinAuthTesting
import XCTest

final class FakeDeviceKeyStoreTests: XCTestCase {
    func testFakeStoreCreatesReadsAndSignsWithOnePrompt() async throws {
        let store = FakeDeviceKeyStore()
        let id = DeviceKeyID.generate()
        let createdOutcome = await store.create(id, biometry: true)
        let readOutcome = await store.publicKey(id)
        let created = try XCTUnwrap(createdOutcome.value)
        let read = try XCTUnwrap(readOutcome.value)
        let promptsAfterRead = await store.prompts
        let signed = await store.sign(id, data: Data([1, 2, 3]))
        let signature = try XCTUnwrap(signed.value)
        let promptsAfterSign = await store.prompts
        XCTAssertEqual(created, read)
        XCTAssertEqual(promptsAfterRead, 1)
        XCTAssertEqual(promptsAfterSign, 2)
        XCTAssertEqual(signature.raw.count, 64)
        XCTAssertTrue(signature.unlock.biometry)
    }
}
