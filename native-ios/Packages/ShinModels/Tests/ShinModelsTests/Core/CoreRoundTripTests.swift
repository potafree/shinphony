import Foundation
import XCTest
@testable import ShinModels

func jsonValue(_ string: String) throws -> JSONValue {
    let decoder = JSONDecoder()
    return try decoder.decode(JSONValue.self, from: Data(string.utf8))
}

func encodedValue<T: Encodable>(_ value: T) throws -> JSONValue {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys]
    return try decoderValue(encoder.encode(value))
}

func decoderValue(_ data: Data) throws -> JSONValue {
    try JSONDecoder().decode(JSONValue.self, from: data)
}

func decodeModel<T: Decodable>(_ type: T.Type, _ string: String) throws -> T {
    try JSONDecoder().decode(type, from: Data(string.utf8))
}

final class CoreRoundTripTests: XCTestCase {

    func testMissingFalseTrueFormerAndFutureFieldsRoundTrip() throws {
        for provenance: Bool? in [nil, false, true] {
            let tab = TerminalWorkspaceTabState(id: "tab", serverId: "srv", title: "Pi",
                hasCustomTitle: provenance, formerTitle: "Old", formerHasCustomTitle: provenance,
                unknownFields: ["future": .int(7)])
            let encoded = try JSONEncoder().encode(tab)
            let restored = try JSONDecoder().decode(TerminalWorkspaceTabState.self, from: encoded)
            XCTAssertEqual(restored, tab)
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
            XCTAssertEqual(object["hasCustomTitle"] as? Bool, provenance)
            XCTAssertEqual(object["formerHasCustomTitle"] as? Bool, provenance)
            XCTAssertEqual(object["future"] as? Int, 7)
        }
    }

    func testHCNameSurvivesNotificationStrippingWithoutIdentityDrift() throws {
        let old = RemoteSessionTarget(manager: .hc, name: "peer/t1", hcCoreId: "core", hcCreatedMs: 1)
        var named = old
        named.hcName = "新名字"
        named.notificationEvent = "event"
        named.notificationBinary = String(repeating: "a", count: 64)
        let stripped = named.withoutNotification()
        XCTAssertEqual(stripped.identity, old.identity)
        XCTAssertEqual(stripped.hcName, "新名字")
        let restored = try JSONDecoder().decode(RemoteSessionTarget.self, from: JSONEncoder().encode(stripped))
        XCTAssertEqual(restored, stripped)
        XCTAssertTrue(old.sameIdentity(restored))
    }


    func testServerProfileSampleRoundTrips() throws {
        let sample = """
        {"id":"srv-1","name":"Home","host":"example.local","port":22,"username":"deploy","authMethod":"sshKey","identityFile":null,"identityKeyId":"key-1","workspacePath":"/srv","jumpChain":[{"id":"jump-1","name":"Bastion","host":"bastion.local","port":2222,"username":"ops","identityFile":null,"identityKeyId":null,"authMethod":null,"linkedServerId":null},{"id":"jump-2","name":null,"host":"192.0.2.9","port":22,"username":null,"identityFile":"~/.ssh/id","identityKeyId":null,"passwordRemoved":true,"protectedPasswordRef":"ref-2","authMethod":"password","linkedServerId":"srv-9","inheritIdentity":false,"credentialSourceId":"cred-1","allowSecretFallback":false}],"lastHopMode":"remoteSsh","moshSettings":{"udpHost":"203.0.113.7","portRangeStart":60001,"portRangeEnd":60009},"tmuxPrefix":"ctrl+a","tmuxControlCommand":"ssh -T demo-host","colorTag":"purple","passwordRemoved":true,"protectedPasswordRef":"ref-1","protectedPasswordBinding":"bind-1"}
        """
        let profile = try decodeModel(ServerProfile.self, sample)
        XCTAssertEqual(try encodedValue(profile), try jsonValue(sample))
        XCTAssertEqual(profile.jumpChain.count, 2)
        XCTAssertEqual(profile.jumpChain[1].protectedPasswordRef, "ref-2")
        XCTAssertFalse(profile.jumpChain[1].inheritIdentity)
        XCTAssertFalse(profile.jumpChain[1].allowSecretFallback)
        XCTAssertEqual(profile.moshSettings?.portRangeStart, 60001)
    }

    func testStoredSshKeySampleRoundTrips() throws {
        let sample = """
        {"id":"key-1","name":"Deploy","createdAt":"2024-01-02T03:04:05.000Z","comment":"prod","passphrase":true}
        """
        let key = try decodeModel(StoredSshKey.self, sample)
        XCTAssertEqual(try encodedValue(key), try jsonValue(sample))
        XCTAssertEqual(key.name, "Deploy")
        XCTAssertEqual(key.passphrase, true)
    }

    func testTerminalWorkspaceSampleRoundTrips() throws {
        let sample = """
        {"version":2,"tabs":[{"id":"tab-1","serverId":"srv-1","title":"Logs","isPinnedForBackground":false,"remoteTarget":{"sessionId":null,"rexInstanceId":null,"rexSessionId":null,"rexSocket":null,"rexSessionLabel":null,"serverPid":null,"sessionCreated":null,"directory":null,"agent":null,"activity":null,"observedAt":null,"hcCoreId":null,"hcCreatedMs":null,"hcPid":null,"hcSocket":null,"hcSession":"default","hcWindows":false,"hcSpace":null,"hcTabIndex":null,"hcSpaceId":null,"hcTabId":null,"hcPinned":null,"hcParent":null,"hcMessage":null,"displayName":null,"manager":"tmux","name":"main","isAttached":true,"windowCount":2,"notificationEvent":null,"notificationBinary":null},"lastMode":1,"lastOpenedAt":"2026-05-28T00:00:00.000Z","isPlaceholder":false,"showOnHome":true,"formerTitle":"Old","formerCause":"pro_required","lostTarget":true},{"id":"tab-2","serverId":"srv-2","title":"Deploy","isPinnedForBackground":true,"remoteTarget":null,"lastMode":0,"lastOpenedAt":null,"isPlaceholder":false,"showOnHome":false}],"activeSessionId":"tab-2"}
        """
        let layout = try decodeModel(TerminalWorkspaceLayout.self, sample)
        XCTAssertEqual(try encodedValue(layout), try jsonValue(sample))
        XCTAssertEqual(layout.tabs.first?.remoteTarget?.name, "main")
        XCTAssertEqual(layout.tabs.first?.formerTarget, nil)
    }

    func testServerProfileUnknownFieldPreserved() throws {
        let sample = """
        {"id":"srv-1","name":"Home","host":"h","port":22,"username":"u","authMethod":"password","identityFile":null,"identityKeyId":null,"workspacePath":null,"jumpChain":[],"lastHopMode":"proxyJump","moshSettings":null,"tmuxPrefix":null,"tmuxControlCommand":null,"colorTag":"automatic","futureField":{"nested":[1,true,null]}}
        """
        let profile = try decodeModel(ServerProfile.self, sample)
        XCTAssertEqual(try encodedValue(profile), try jsonValue(sample))
        XCTAssertEqual(profile.unknownFields["futureField"], JSONValue.object(["nested": .array([.int(1), .bool(true), .null])]))
    }

    func testStoredSshKeyUnknownFieldPreserved() throws {
        let sample = """
        {"id":"k","name":"N","createdAt":"2024-01-02T03:04:05.000Z","comment":null,"futureNumber":3.5}
        """
        let key = try decodeModel(StoredSshKey.self, sample)
        XCTAssertEqual(try encodedValue(key), try jsonValue(sample))
    }

    func testRemoteSessionTargetUnknownFieldPreserved() throws {
        let sample = """
        {"sessionId":"$1","rexInstanceId":null,"rexSessionId":null,"rexSocket":null,"rexSessionLabel":null,"serverPid":4242,"sessionCreated":100,"directory":"/srv","agent":null,"activity":null,"observedAt":null,"hcCoreId":null,"hcCreatedMs":null,"hcPid":null,"hcSocket":null,"hcSession":"default","hcWindows":false,"hcSpace":null,"hcTabIndex":null,"hcSpaceId":null,"hcTabId":null,"hcPinned":null,"hcParent":null,"hcMessage":null,"displayName":null,"manager":"tmux","name":"main","isAttached":null,"windowCount":null,"notificationEvent":null,"notificationBinary":null,"futureField":"x"}
        """
        let target = try decodeModel(RemoteSessionTarget.self, sample)
        XCTAssertEqual(try encodedValue(target), try jsonValue(sample))
        XCTAssertEqual(target.serverPid, 4242)
    }

    func testTerminalWorkspaceUnknownFieldPreserved() throws {
        let sample = """
        {"version":2,"tabs":[{"id":"t1","serverId":"s1","title":"T","isPinnedForBackground":false,"remoteTarget":null,"lastMode":0,"lastOpenedAt":null,"isPlaceholder":false,"showOnHome":true,"futureTabField":7}],"activeSessionId":null,"futureLayoutField":"y"}
        """
        let layout = try decodeModel(TerminalWorkspaceLayout.self, sample)
        XCTAssertEqual(try encodedValue(layout), try jsonValue(sample))
    }

    func testHcHerdrMobileMetadataRoundTripsAndComputesUnreadAndFinished() throws {
        let finished = RemoteSessionTarget(
            manager: .hc,
            name: "t7",
            activity: nil,
            observedAt: Date(timeIntervalSince1970: 1_760_000_300),
            hcCoreId: "core-1",
            hcCreatedMs: 1_760_000_000_000,
            hcStatusMs: 1_760_000_200_000,
            hcFinishedMs: 1_760_000_300_000,
            hcExitCode: 1,
            hcReason: "exited",
            hcTitle: "Database migration",
            hcTurn: 2,
            hcSeenTurn: 1,
            displayName: "Database migration"
        )
        var target = finished
        target.hcState = "finished"
        XCTAssertTrue(target.isHcFinished)
        XCTAssertTrue(target.isHcUnread)

        let data = try JSONEncoder().encode(target)
        let decoded = try JSONDecoder().decode(RemoteSessionTarget.self, from: data)
        XCTAssertEqual(decoded, target)
        XCTAssertTrue(decoded.isHcFinished)
        XCTAssertTrue(decoded.isHcUnread)

        var seen = decoded
        seen.hcSeenTurn = 2
        XCTAssertFalse(seen.isHcUnread)

        var working = decoded
        working.hcState = "live"
        working.activity = "working"
        XCTAssertFalse(working.isHcFinished)
        XCTAssertFalse(working.isHcUnread)
    }
}
