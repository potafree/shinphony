import Foundation
import ShinModels
import ShinStore
import XCTest
@testable import ShinPairing

final class PhoneTagTests: XCTestCase {
    let fingerprint = "SHA256:abcdefghijklmnopqrstuvwxyz0123456789ABCDEFG"

    func testIs32HexStableAcrossRestartAndReinstall() async throws {
        let keychain = MemoryPhoneSecretStore()
        let first = try await PhoneTags(store: keychain).forHostKey(fingerprint)
        XCTAssertNotNil(first.range(of: "^[0-9a-f]{32}$", options: .regularExpression))
        let restarted = try await PhoneTags(store: keychain).forHostKey(fingerprint)
        let reinstalled = try await PhoneTags(store: keychain).forHostKey(fingerprint)
        XCTAssertEqual(restarted, first)
        XCTAssertEqual(reinstalled, first)
        let writes = await keychain.writes
        XCTAssertEqual(writes, 1)
        let value = await keychain.value
        XCTAssertNotNil(value?.range(of: "^[0-9a-f]{64}$", options: .regularExpression))
    }

    func testDiffersPerHostKeyAndPerPhone() async throws {
        let keychain = MemoryPhoneSecretStore()
        let tags = PhoneTags(store: keychain)
        let a = try await tags.forHostKey("SHA256:aaaa")
        let b = try await tags.forHostKey("SHA256:bbbb")
        XCTAssertNotEqual(a, b)
        let otherPhone = try await PhoneTags(store: MemoryPhoneSecretStore()).forHostKey("SHA256:aaaa")
        XCTAssertNotEqual(otherPhone, a)
        let secret = try await XCTUnwrapAsync(await keychain.value)
        XCTAssertFalse(String(describing: tags).contains(secret))
    }

    func testIsHmacSha256SecretFingerprintTruncatedTo32Hex() {
        let zero = String(repeating: "00", count: 32)
        XCTAssertNotNil(PhoneTags.derive(secretHex: zero, fingerprint: "SHA256:aaaa").range(of: "^[0-9a-f]{32}$", options: .regularExpression))
        XCTAssertEqual(PhoneTags.derive(secretHex: zero, fingerprint: "SHA256:aaaa"), PhoneTags.derive(secretHex: zero, fingerprint: "SHA256:aaaa"))
        XCTAssertNotEqual(PhoneTags.derive(secretHex: zero, fingerprint: "SHA256:aaaa"),
                          PhoneTags.derive(secretHex: String(repeating: "01", count: 32), fingerprint: "SHA256:aaaa"))
        XCTAssertEqual(PhoneTags.derive(secretHex: zero, fingerprint: "SHA256:aaaa"), "fa915a4e3ffe36383de164885dea0dfa")
    }

    func testACorruptSecretIsReplacedNeverUsed() async throws {
        let keychain = MemoryPhoneSecretStore(value: "not-hex")
        let tag = try await PhoneTags(store: keychain).forHostKey("SHA256:aaaa")
        XCTAssertNotNil(tag.range(of: "^[0-9a-f]{32}$", options: .regularExpression))
        let value = await keychain.value
        XCTAssertNotNil(value?.range(of: "^[0-9a-f]{64}$", options: .regularExpression))
    }

    func testComesFromTheTrustedKeyOfADirectConnectionOnly() async throws {
        let tags = PhoneTags(store: MemoryPhoneSecretStore())
        let known = [KnownHostEntry(host: "mac.local", port: 22, keyType: "ssh-ed25519", fingerprint: "SHA256:aaaa", trustedAt: "")]
        let direct = await phoneTagForHost(host: "mac.local", port: 22, viaJumpHostSsh: false, tags: tags, knownHosts: known)
        let expected = try await tags.forHostKey("SHA256:aaaa")
        XCTAssertEqual(direct, expected)
        let jumped = await phoneTagForHost(host: "mac.local", port: 22, viaJumpHostSsh: true, tags: tags, knownHosts: known)
        XCTAssertNil(jumped)
        let unknown = await phoneTagForHost(host: "other.local", port: 22, viaJumpHostSsh: false, tags: tags, knownHosts: known)
        XCTAssertNil(unknown)
    }
}

final class HookPairingFlowTests: XCTestCase {
    let target = HookPairingTarget(profile: "own-profile", lane: .production, hostId: "host-one")
    var runner: FakeHookRunner!

    override func setUp() {
        runner = FakeHookRunner()
    }

    var flow: HookPairingFlow { HookPairingFlow(runner: runner) }

    func testAFreshPairSendsTheTagAndReportsTheOtherPairings() async throws {
        await runner.configure {
            $0.phoneTagged = false
            $0.listed = [listedPairing("own-profile", thisPhone: .bool(true), isPrivate: true),
                         listedPairing("old-a", thisPhone: .bool(true)), listedPairing("old-b")]
        }
        let reach = try await flow.reach(target, phone: phoneHex, liveActivityLines: false, checkOnly: false, code: { String(repeating: "b", count: 43) })
        let pair = try await XCTUnwrapAsync(await runner.inputs("pair").first { $0["code"] != nil })
        XCTAssertEqual(pair["phone"], .string(phoneHex))
        let pairingsInputs = await runner.inputs("pairings")
        XCTAssertEqual(pairingsInputs, [["phone": .string(phoneHex)]])
        let report = try XCTUnwrap(reach.report)
        XCTAssertTrue(report.afterNewPairing)
        XCTAssertEqual(report.ownProfile, "own-profile")
        XCTAssertEqual(report.others.map(\.profile), ["old-a", "old-b"])
        XCTAssertEqual(report.others.first?.device, .thisPhone)
        XCTAssertEqual(report.others.last?.device, .unknown)
    }

    func testAnOldHookGetsNoTagAndNoListAndSetupStillWorks() async throws {
        await runner.configure { $0.phoneTagged = nil }
        let reach = try await flow.reach(target, phone: phoneHex, liveActivityLines: false, checkOnly: false, code: { "code" })
        XCTAssertTrue(reach.paired)
        let calls = await runner.calls
        XCTAssertTrue(calls.compactMap(\.input).allSatisfy { $0["phone"] == nil })
        XCTAssertNil(reach.report)
        let commands = await runner.commands
        XCTAssertFalse(commands.contains("pairings"))
    }

    func testAnUntaggedPairingIsTaggedInPlaceOnTheNextReach() async throws {
        await runner.configure {
            $0.paired = true
            $0.isPrivate = true
            $0.liveActivityLines = false
            $0.phoneTagged = false
        }
        _ = try await flow.reach(target, phone: phoneHex, liveActivityLines: false, checkOnly: false, code: { "unused" })
        let update = try await XCTUnwrapAsync(await runner.inputs("pair").first { $0["phone"] != nil && $0["code"] == nil })
        XCTAssertEqual(update["phone"], .string(phoneHex))
        XCTAssertNil(update["e2e"])
        XCTAssertNil(update["liveActivityLines"])
    }

    func testATaggedPairingIsNotRewritten() async throws {
        await runner.configure {
            $0.paired = true
            $0.liveActivityLines = false
            $0.phoneTagged = true
        }
        _ = try await flow.reach(target, phone: phoneHex, liveActivityLines: false, checkOnly: false, code: { "unused" })
        let updates = await runner.inputs("pair").filter { $0["code"] == nil && $0["phone"] != nil }
        XCTAssertTrue(updates.isEmpty)
        let status = await runner.inputs("pairing-status")
        XCTAssertNil(status.first?["phone"])
    }

    func testTheTagRidesAlongWithAnotherInPlaceUpdate() async throws {
        await runner.configure {
            $0.paired = true
            $0.liveActivityLines = false
            $0.phoneTagged = true
        }
        _ = try await flow.reach(target, phone: phoneHex, liveActivityLines: true, checkOnly: false, code: { "unused" })
        let update = try await XCTUnwrapAsync(await runner.inputs("pair").first { $0["liveActivityLines"] == .bool(true) && $0["code"] == nil })
        XCTAssertEqual(update["phone"], .string(phoneHex))
    }

    func testAStatusCheckListsPairingsWithoutTheNewPairingFlag() async throws {
        await runner.configure {
            $0.phoneTagged = true
            $0.listed = [listedPairing("own-profile", thisPhone: .bool(true))]
        }
        _ = try await flow.reach(target, phone: nil, liveActivityLines: nil, checkOnly: false, code: { "code" })
        await runner.configure {
            $0.listed = [listedPairing("own-profile", thisPhone: .bool(true)), listedPairing("old-a", thisPhone: .bool(false))]
        }
        let reach = try await flow.reach(target, phone: phoneHex, liveActivityLines: nil, checkOnly: true, code: { "unused" })
        let report = try XCTUnwrap(reach.report)
        XCTAssertFalse(report.afterNewPairing)
        XCTAssertEqual(report.others.map(\.device), [.other])
    }

    func testRetireSendsTheProfilesAndReturnsTheNewList() async throws {
        await runner.configure {
            $0.phoneTagged = true
            $0.paired = true
            $0.listed = [listedPairing("own-profile", thisPhone: .bool(true)), listedPairing("old-a", thisPhone: .bool(true)),
                         listedPairing("old-b")]
        }
        let report = try await flow.retire(target, profiles: ["old-a", "old-b"], phone: phoneHex)
        let last = await runner.inputs("pairings").last
        XCTAssertEqual(last, ["phone": .string(phoneHex), "retireProfiles": .array([.string("old-a"), .string("old-b")])])
        XCTAssertTrue(report.others.isEmpty)
        let commands = await runner.commands
        XCTAssertEqual(commands, ["pairings"])
    }

    func testARetireErrorReachesTheCaller() async throws {
        await runner.configure {
            $0.phoneTagged = true
            $0.pairingsFail = true
        }
        do {
            _ = try await flow.retire(target, profiles: ["gone"], phone: nil)
            XCTFail("retire error swallowed")
        } catch {
            XCTAssertEqual(error as? PairingError, .hook(code: "unknown_profile"))
        }
    }
}

final class HostPairingsReportTests: XCTestCase {
    func testRejectsMalformedRowsAndNeverKeepsSecrets() throws {
        var bad = listedPairing("bad").objectValue!
        bad["thisPhone"] = .string("maybe")
        let report = try XCTUnwrap(HostPairingsReport.parse([
            "pairings": .array([listedPairing("own"), listedPairing("ok"),
                                .object(["profile": .string("x"), "hostToken": .string("secret")]), .object(bad)]),
        ], hostId: "h", ownProfile: "own", afterNewPairing: false))
        XCTAssertEqual(report.others.map(\.profile), ["ok"])
        XCTAssertFalse(String(describing: report).contains("secret"))
        XCTAssertNil(HostPairingsReport.parse(["nope": .int(1)], hostId: "h", ownProfile: "own", afterNewPairing: false))
    }
}

@MainActor
final class HostPairingsSheetModelTests: XCTestCase {
    struct RetireFailure: Error {}

    func report(afterNewPairing: Bool = true) -> HostPairingsReport {
        HostPairingsReport.parse([
            "pairings": .array([
                listedPairing("own", thisPhone: .bool(true)),
                listedPairing("mine-old", thisPhone: .bool(true), lastCode: "accepted"),
                listedPairing("other", thisPhone: .bool(false), isPrivate: true),
                listedPairing("unknown", lastCode: nil),
            ]),
        ], hostId: "h", ownProfile: "own", afterNewPairing: afterNewPairing)!
    }

    let now = iso("2026-11-30T09:00:00Z")

    func model(_ report: HostPairingsReport, hostName: String? = nil,
               retire: @escaping @MainActor ([String]) async throws -> HostPairingsReport? = { _ in nil }) -> HostPairingsSheetModel? {
        HostPairingsSheetModel(report: report, hostName: hostName, now: now, timeZone: TimeZone(identifier: "UTC")!, onRetire: retire)
    }

    func testThisPhoneIsPreSelectedOthersAreNot() throws {
        let sheet = try XCTUnwrap(model(report()))
        XCTAssertEqual(sheet.message, "This computer also sends notifications to 3 other pairings. Tap to choose which to remove.")
        XCTAssertTrue(sheet.isSelected("mine-old"))
        XCTAssertFalse(sheet.isSelected("other"))
        XCTAssertFalse(sheet.isSelected("unknown"))
        XCTAssertFalse(sheet.rows.map(\.profile).contains("own"))
    }

    func testRound2OneHeaderLineNamedAfterTheComputer() throws {
        let sheet = try XCTUnwrap(model(report(), hostName: "Mac mini"))
        XCTAssertEqual(sheet.title, "Other pairings on Mac mini")
        XCTAssertEqual(sheet.message, "Mac mini also sends notifications to 3 other pairings. Tap to choose which to remove.")
        XCTAssertFalse(sheet.message.contains("so you get each"))
        XCTAssertEqual(try XCTUnwrap(model(report())).title, "Other pairings")
    }

    func testRound2ResultsInPlainWordsLanesMapped() throws {
        func row(_ profile: String, _ lane: String, _ code: String?) -> JSONValue {
            listedPairing(profile, lastCode: code, lane: lane, lastAt: "2026-11-30T07:00:00Z")
        }
        let report = try XCTUnwrap(HostPairingsReport.parse([
            "pairings": .array([row("own", "production", "accepted"), row("ok", "production", "accepted"),
                                row("gone", "sandbox", "http_401"), row("unauth", "testflight", "unauthorized"),
                                row("err", "production", "http_500")]),
        ], hostId: "h", ownProfile: "own", afterNewPairing: false))
        let sheet = try XCTUnwrap(model(report))
        func row(_ profile: String) -> HostPairingsSheetModel.Row { sheet.rows.first { $0.profile == profile }! }
        XCTAssertEqual(row("ok").subtitle, "Not encrypted · delivered 2 h ago")
        XCTAssertEqual(row("gone").subtitle, "Not encrypted · Development build · refused by the relay 2 h ago")
        XCTAssertTrue(row("unauth").subtitle.contains("TestFlight · refused by the relay"))
        XCTAssertEqual(row("err").subtitle, "Not encrypted · failed 2 h ago")
        XCTAssertEqual(row("gone").title, "Unknown device · no longer reachable")
        XCTAssertEqual(row("ok").title, "Unknown device")
    }

    func testRound2RemoveSelectedIsNeutralAndOffWithNothingSelectedTheConfirmationNamesTheCount() throws {
        let sheet = try XCTUnwrap(model(report()))
        XCTAssertTrue(sheet.removeEnabled)
        XCTAssertEqual(sheet.removeStyle, .destructive)
        sheet.toggle("mine-old")
        XCTAssertFalse(sheet.removeEnabled)
        XCTAssertEqual(sheet.removeStyle, .neutral)
        sheet.toggle("other")
        sheet.toggle("unknown")
        sheet.requestRemove()
        XCTAssertEqual(sheet.confirmation?.title, "Remove 2 pairings?")
    }

    func testRowsStayTwoLinesALastResultReplacesTheDate() throws {
        let sheet = try XCTUnwrap(model(report()))
        let mine = try XCTUnwrap(sheet.rows.first { $0.profile == "mine-old" })
        let unknown = try XCTUnwrap(sheet.rows.first { $0.profile == "unknown" })
        XCTAssertFalse(mine.subtitle.contains("added"))
        XCTAssertTrue(unknown.subtitle.contains("nothing sent yet"))
        XCTAssertTrue(unknown.subtitle.contains("added 12 Oct"))
    }

    func testRemoveSelectedConfirmsThenRetiresTheSelection() async throws {
        var retired: [[String]] = []
        let sheet = try XCTUnwrap(model(report(), retire: { retired.append($0); return nil }))
        sheet.toggle("unknown")
        sheet.requestRemove()
        XCTAssertTrue(retired.isEmpty)
        await sheet.confirmRemove()
        XCTAssertEqual(retired, [["mine-old", "unknown"]])
        XCTAssertTrue(sheet.isClosed)
    }

    func testKeepAllClosesWithoutRetiring() throws {
        var calls = 0
        let sheet = try XCTUnwrap(model(report(), retire: { _ in calls += 1; return nil }))
        sheet.keepAll()
        XCTAssertEqual(calls, 0)
        XCTAssertTrue(sheet.isClosed)
    }

    func testAFailedRetireStaysOpenAndSaysSo() async throws {
        let sheet = try XCTUnwrap(model(report(), retire: { _ in throw PairingError.hook(code: "unknown_profile") }))
        sheet.requestRemove()
        await sheet.confirmRemove()
        XCTAssertFalse(sheet.isClosed)
        XCTAssertEqual(sheet.error, "Could not remove the pairings (unknown_profile). Nothing was removed if the computer did not answer. Try again later.")
        let unreachable = try XCTUnwrap(model(report(), retire: { _ in throw RetireFailure() }))
        unreachable.requestRemove()
        await unreachable.confirmRemove()
        XCTAssertEqual(unreachable.error, "Could not reach the computer. Try again later.")
    }

    func testNothingToShowNoSheet() throws {
        let lonely = try XCTUnwrap(HostPairingsReport.parse(["pairings": .array([listedPairing("own", thisPhone: .bool(true))])],
                                                           hostId: "h", ownProfile: "own", afterNewPairing: true))
        XCTAssertNil(model(lonely))
    }
}

@MainActor
final class HostPairingsBoardTests: XCTestCase {
    func report(_ rows: [JSONValue]) -> HostPairingsReport {
        HostPairingsReport.parse(["pairings": .array(rows)], hostId: "h", ownProfile: "own", afterNewPairing: false)!
    }

    func testNoListFromTheComputerNoRow() {
        let board = HostPairingsBoard()
        XCTAssertNil(board.otherPairingsRow(hostId: "h"))
    }

    func testTheRowOpensTheSheetAndRemovesTheSelection() async throws {
        let board = HostPairingsBoard()
        var changes = 0
        board.onChange = { changes += 1 }
        board.put(report([listedPairing("own", thisPhone: .bool(true)), listedPairing("mine-old", thisPhone: .bool(true))]))
        let row = try XCTUnwrap(board.otherPairingsRow(hostId: "h"))
        var retired: [[String]] = []
        let sheet = try XCTUnwrap(HostPairingsSheetModel(report: row, hostName: "Mac mini", now: iso("2026-11-30T09:00:00Z"),
                                                         timeZone: TimeZone(identifier: "UTC")!,
                                                         onRetire: { retired.append($0); return nil }))
        sheet.requestRemove()
        await sheet.confirmRemove()
        XCTAssertEqual(retired, [["mine-old"]])
        board.put(report([listedPairing("own", thisPhone: .bool(true))]))
        XCTAssertNil(board.otherPairingsRow(hostId: "h"))
        XCTAssertEqual(changes, 2)
    }
}
