import Foundation
import ShinModels
import ShinStore
import XCTest

final class ServerPlatformStoreTests: XCTestCase {
    func testNormalizeCanonicalizesDarwinLinuxWindowsAndMSYSVariantsAndRejectsNoise() {
        for (raw, canonical) in [("Darwin", "Darwin"), ("  darwin ", "Darwin"), ("macOS", "Darwin"), ("Linux", "Linux"), ("windows", "Windows"), ("MINGW64_NT-10.0-26100", "Windows"), ("MSYS_NT-10.0", "Windows"), ("CYGWIN_NT-10.0", "Windows"), ("FreeBSD", "FreeBSD"), ("  \nLinux\r\n", "Linux")] {
            XCTAssertEqual(ServerPlatformStore.normalize(raw), canonical)
        }
        for raw in ["", " ", "hello world", "Linux;ls", "Linux\u{7}", String(repeating: "a", count: 33)] {
            XCTAssertNil(ServerPlatformStore.normalize(raw))
        }
    }

    func testRecordWritesFlutterPrefixedKeyOnceAndSkipsRedundantWrites() async {
        let backend = InMemoryDefaultsBackend()
        let defaults = DefaultsStore(backend: backend)
        let receipt = await defaults.migrationRead().receipt
        await ServerPlatformStore.record(serverID: "s", platform: "msys", defaults: defaults, receipt: receipt)
        await ServerPlatformStore.record(serverID: "s", platform: "WINDOWS", defaults: defaults, receipt: receipt)
        let value = await ServerPlatformStore.read(serverID: "s", defaults: defaults)
        let writes = await backend.mutationCount
        let keys = await backend.storedKeys()
        XCTAssertEqual(value, "Windows")
        XCTAssertEqual(writes, 1)
        XCTAssertEqual(keys, ["flutter.shinphony.serverPlatforms.v1"])
    }

    func testRemoveAndKeepOnlyPruneEditedOrDeletedServers() async {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let receipt = await defaults.migrationRead().receipt
        async let aWrite: Void = ServerPlatformStore.record(serverID: "a", platform: "Linux", defaults: defaults, receipt: receipt)
        async let bWrite: Void = ServerPlatformStore.record(serverID: "b", platform: "Linux", defaults: defaults, receipt: receipt)
        async let cWrite: Void = ServerPlatformStore.record(serverID: "c", platform: "Linux", defaults: defaults, receipt: receipt)
        _ = await (aWrite, bWrite, cWrite)
        await ServerPlatformStore.remove(serverID: "a", defaults: defaults, receipt: receipt)
        await ServerPlatformStore.keep(only: ["a", "b"], defaults: defaults, receipt: receipt)
        let a = await ServerPlatformStore.read(serverID: "a", defaults: defaults)
        let b = await ServerPlatformStore.read(serverID: "b", defaults: defaults)
        let c = await ServerPlatformStore.read(serverID: "c", defaults: defaults)
        XCTAssertNil(a)
        XCTAssertEqual(b, "Linux")
        XCTAssertNil(c)
    }

    func testReadHandlesMissingOrCorruptJSONGracefully() async throws {
        let defaults = DefaultsStore(backend: InMemoryDefaultsBackend())
        let missing = await ServerPlatformStore.read(serverID: "s", defaults: defaults)
        let broken = DefaultsStore(backend: InMemoryDefaultsBackend(values: [
            "flutter.shinphony.serverPlatforms.v1": .string("[]")
        ]))
        let corrupt = await ServerPlatformStore.read(serverID: "s", defaults: broken)
        XCTAssertNil(missing)
        XCTAssertNil(corrupt)
    }
}
