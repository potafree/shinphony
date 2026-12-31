import CryptoKit
import Foundation
import ShinModels
import XCTest
@testable import ShinPairing

final class PairingsContractTests: XCTestCase {
    var validator: SchemaValidator!

    override func setUpWithError() throws {
        validator = SchemaValidator(schema: try Fixtures.schema)
    }

    static func sums(_ dir: URL) -> [String: String] {
        var sums: [String: String] = [:]
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            sums[file.lastPathComponent] = SHA256.hash(data: (try? Data(contentsOf: file)) ?? Data()).map { String(format: "%02x", $0) }.joined()
        }
        let schema = dir.lastPathComponent == "pairings" && FileManager.default.fileExists(atPath: dir.appendingPathComponent("schema").path)
            ? dir.appendingPathComponent("schema")
            : dir.deletingLastPathComponent().appendingPathComponent("schema")
        let schemaFiles = (try? FileManager.default.contentsOfDirectory(at: schema, includingPropertiesForKeys: nil)) ?? []
        for file in schemaFiles where file.lastPathComponent.contains("pairings-v1.") {
            sums["schema/" + file.lastPathComponent] = SHA256.hash(data: (try? Data(contentsOf: file)) ?? Data()).map { String(format: "%02x", $0) }.joined()
        }
        return sums
    }

    func testTheCopyMatchesItsSHA256SUMS() throws {
        var listed: [String: String] = [:]
        for line in try Fixtures.pairing("SHA256SUMS").split(separator: "\n") {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count == 2 { listed[String(parts[1])] = String(parts[0]) }
        }
        XCTAssertEqual(Self.sums(Fixtures.pairingsDir), listed)
    }

    func testTheCopyMatchesTheHooksTestdataPairingsAndSchema() throws {
        let parent = Fixtures.repoRoot.deletingLastPathComponent()
        let candidates = ProcessInfo.processInfo.environment["SHINPHONY_HOOK_CHECKOUT"].map { [URL(fileURLWithPath: $0)] }
            ?? [parent.appendingPathComponent("shinphony-hook"), parent.appendingPathComponent("ShinphonyHook")]
        guard let hookPairings = candidates.map({ $0.appendingPathComponent("testdata/pairings") })
            .first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw XCTSkip("No Hook checkout with testdata/pairings in \(candidates.map(\.path)); the copy is checked against its SHA256SUMS only.")
        }
        XCTAssertEqual(Self.sums(Fixtures.pairingsDir), Self.sums(hookPairings),
                       "The Hook's pairings contract changed: run tool/sync_pairings_fixtures.sh and rerun this test.")
    }

    func testTheHookFixturesSatisfyTheSchemaValidatorCheck() throws {
        for (file, def) in [
            ("pair-input.json", "pairInput"), ("pair-update-input.json", "pairInput"),
            ("pair-update-output.json", "pairUpdateOutput"), ("pair-update-other-output.json", "pairUpdateOutput"),
            ("pairing-status-input.json", "pairingStatusInput"), ("pairing-status-output.json", "pairingStatusOutput"),
            ("pairing-status-untagged.json", "pairingStatusOutput"), ("pairings-json-output.json", "pairingsJsonOutput"),
            ("pairings-stdin-input.json", "pairingsInput"), ("pairings-stdin-output.json", "pairingsOutput"),
            ("retire-profile-output.json", "retireProfileOutput"), ("retire-unknown-output.json", "error"),
        ] {
            let value = JSONValue.object(try Fixtures.pairingObject(file))
            XCTAssertEqual(validator.errors(value, def: def), [], file)
        }
        XCTAssertFalse(validator.satisfies(.object(["pairings": .array([]), "token": .string("x")]), "pairingsJsonOutput"))
        XCTAssertFalse(validator.satisfies(.object(["phone": .string("ABC")]), "pairingsInput"))
    }

    func testTheAppsPhoneTagAndProfileFitTheSchema() {
        let tag = PhoneTags.derive(secretHex: String(repeating: "ab", count: 32), fingerprint: "SHA256:aaaa")
        XCTAssertNotNil(tag.range(of: validator.pattern("phone"), options: .regularExpression))
        for profile in ["ok_1", "phone", String(repeating: "x", count: 64), "dot.ted", String(repeating: "x", count: 65), ""] {
            XCTAssertEqual(HostPairing.isValidProfile(profile),
                           profile.range(of: validator.pattern("profile"), options: .regularExpression) != nil, profile)
        }
    }

    func testPairingsJsonAndStdin() throws {
        for file in ["pairings-json-output.json", "pairings-stdin-output.json"] {
            let object = try Fixtures.pairingObject(file)
            let report = try XCTUnwrap(HostPairingsReport.parse(object, hostId: "h", ownProfile: "B", afterNewPairing: false))
            guard case let .array(all)? = object["pairings"] else { return XCTFail(file) }
            XCTAssertEqual(report.pairings.count, all.count, file)
            let c = try XCTUnwrap(report.others.first { $0.profile == "C" })
            let d = try XCTUnwrap(report.others.first { $0.profile == "D" })
            XCTAssertEqual(c.device, .unknown)
            XCTAssertEqual(d.device, .other)
            XCTAssertEqual(c.created, iso("2026-10-03T08:00:00Z"))
            let b = try XCTUnwrap(report.pairings.first { $0.profile == "B" })
            XCTAssertEqual(b.device, .thisPhone)
            XCTAssertTrue(b.isPrivate)
            XCTAssertEqual(b.lastCode, "accepted")
            XCTAssertEqual(b.lastAt, iso("2026-11-30T09:00:00Z"))
        }
    }

    func testAProfileOutsideTheSchemaPatternIsNotShown() throws {
        let rows: [JSONValue] = ["ok_1", "dot.ted", String(repeating: "x", count: 65)].map {
            .object(["profile": .string($0), "lane": .string("sandbox"), "private": .bool(false),
                     "created": .string("2026-10-01T08:00:00Z"), "last": .null, "thisPhone": .string("unknown")])
        }
        let report = try XCTUnwrap(HostPairingsReport.parse(["pairings": .array(rows)], hostId: "h", ownProfile: "own", afterNewPairing: false))
        XCTAssertEqual(report.pairings.map(\.profile), ["ok_1"])
    }

    let target = HookPairingTarget(profile: "phone", lane: .sandbox, hostId: "host")

    func testAFreshPairStatusPairAndPairingsInputs() async throws {
        let notPaired: JSONValue = .object(["paired": .bool(false), "e2eSupported": .bool(true), "phoneTagged": .bool(false)])
        XCTAssertTrue(validator.satisfies(notPaired, "pairingStatusOutput"))
        let runner = FakeHookRunner()
        let overrideText = try notPaired.jsonString()
        let stdinOutput = try Fixtures.pairing("pairings-stdin-output.json")
        await runner.configure {
            $0.phoneTagged = false
            $0.statusOverride = overrideText
            $0.pairingsOutputOverride = stdinOutput
        }
        _ = try await HookPairingFlow(runner: runner).reach(target, phone: phoneHex, liveActivityLines: false, checkOnly: false,
                                                           code: { String(repeating: "b", count: 43) })
        for body in await runner.inputs("pairing-status") {
            XCTAssertEqual(validator.errors(.object(body), def: "pairingStatusInput"), [])
        }
        let pair = try await XCTUnwrapAsync(await runner.inputs("pair").first)
        XCTAssertEqual(validator.errors(.object(pair), def: "pairInput"), [])
        XCTAssertEqual(pair["phone"], .string(phoneHex))
        XCTAssertEqual(.object(pair), JSONValue.object(try Fixtures.pairingObject("pair-input.json")))
        let pairings = await runner.inputs("pairings")
        XCTAssertEqual(pairings.count, 1)
        XCTAssertTrue(validator.satisfies(.object(pairings[0]), "pairingsInput"))
        XCTAssertEqual(pairings[0], ["phone": .string(phoneHex)])
    }

    func testAnUntaggedPairingTheInPlaceUpdateInput() async throws {
        let runner = FakeHookRunner()
        let status = try Fixtures.pairing("pairing-status-untagged.json")
        await runner.configure {
            $0.phoneTagged = false
            $0.statusOverride = status
        }
        _ = try await HookPairingFlow(runner: runner).reach(target, phone: phoneHex, liveActivityLines: false, checkOnly: false, code: { "unused" })
        let updates = await runner.inputs("pair")
        XCTAssertEqual(updates.count, 1)
        XCTAssertEqual(validator.errors(.object(updates[0]), def: "pairInput"), [])
        XCTAssertEqual(updates[0]["phone"], .string(phoneHex))
        XCTAssertNil(updates[0]["code"])
        XCTAssertEqual(updates[0], try Fixtures.pairingObject("pair-update-input.json"))
    }

    func testATaggedPairingGetsNoUpdate() async throws {
        let runner = FakeHookRunner()
        let status = try Fixtures.pairing("pairing-status-output.json")
        await runner.configure {
            $0.phoneTagged = true
            $0.statusOverride = status
        }
        _ = try await HookPairingFlow(runner: runner).reach(target, phone: phoneHex, liveActivityLines: false, checkOnly: false, code: { "unused" })
        let updates = await runner.inputs("pair")
        XCTAssertTrue(updates.isEmpty)
    }

    func testRetireTheInputAndAnUnknownProfileReachesTheUser() async throws {
        let runner = FakeHookRunner()
        let output = try Fixtures.pairing("pairings-stdin-output.json")
        await runner.configure {
            $0.phoneTagged = true
            $0.pairingsOutputOverride = output
        }
        let flow = HookPairingFlow(runner: runner)
        let report = try await flow.retire(target, profiles: ["A"], phone: phoneHex)
        let last = try await XCTUnwrapAsync(await runner.inputs("pairings").last)
        XCTAssertTrue(validator.satisfies(.object(last), "pairingsInput"))
        XCTAssertEqual(last, try Fixtures.pairingObject("pairings-stdin-input.json"))
        XCTAssertEqual(report.pairings.map(\.profile), ["B", "C", "D"])
        await runner.configure {
            $0.pairingsFail = true
            $0.pairingsFailOnStdout = true
        }
        do {
            _ = try await flow.retire(target, profiles: ["Z"], phone: nil)
            XCTFail("unknown profile accepted")
        } catch {
            XCTAssertEqual(error as? PairingError, .hook(code: "unknown_profile"))
        }
    }
}
