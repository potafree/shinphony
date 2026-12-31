import Foundation
import ShinModels

/// Runs one `shinphony-hook <command…>` on the computer with optional JSON on stdin.
public protocol HookCommandRunner: Sendable {
    func run(_ command: [String], input: String?) async throws -> HookCommandResult
}

public struct HookCommandResult: Equatable, Sendable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String

    public init(exitCode: Int32, stdout: String, stderr: String) {
        self.exitCode = exitCode
        self.stdout = stdout
        self.stderr = stderr
    }
}

public enum PairingLane: String, Equatable, Sendable, CaseIterable {
    case sandbox
    case testflight
    case production
}

/// Which notification pairing on the computer a command is about (pairings-v1 `profile`, `lane`, `hostId`).
public struct HookPairingTarget: Equatable, Sendable {
    public let profile: String
    public let lane: PairingLane
    public let hostId: String

    public init(profile: String, lane: PairingLane, hostId: String) {
        self.profile = profile
        self.lane = lane
        self.hostId = hostId
    }

    var json: [String: JSONValue] {
        ["profile": .string(profile), "lane": .string(lane.rawValue), "hostId": .string(hostId)]
    }
}

/// `pairing-status` output. `phoneTagged` is `nil` for a Hook older than phone tags (no tag, no `pairings` command).
public struct HookPairingStatus: Equatable, Sendable {
    public let paired: Bool
    public let isPrivate: Bool?
    public let liveActivityLines: Bool?
    public let phoneTagged: Bool?
    public let thisPhone: Bool?

    public init(object: [String: JSONValue]) throws {
        guard case let .bool(paired)? = object["paired"] else { throw PairingError.invalidResponse }
        func flag(_ key: String) -> Bool? {
            if case let .bool(value)? = object[key] { return value }
            return nil
        }
        self.paired = paired
        isPrivate = flag("private")
        liveActivityLines = flag("liveActivityLines")
        phoneTagged = flag("phoneTagged")
        thisPhone = flag("thisPhone")
    }
}

/// `pair` stdin: a fresh pair with `code`, or the in-place update without it.
public struct HookPairInput: Equatable, Sendable {
    public let target: HookPairingTarget
    public let code: String?
    public let liveActivityLines: Bool?
    public let phone: String?

    public init(object: [String: JSONValue]) throws {
        guard case let .string(profile)? = object["profile"], HostPairing.isValidProfile(profile),
              case let .string(laneText)? = object["lane"], let lane = PairingLane(rawValue: laneText),
              case let .string(hostId)? = object["hostId"]
        else { throw PairingError.invalidResponse }
        target = HookPairingTarget(profile: profile, lane: lane, hostId: hostId)
        if case let .string(value)? = object["code"] { code = value } else { code = nil }
        if case let .bool(value)? = object["liveActivityLines"] { liveActivityLines = value } else { liveActivityLines = nil }
        if case let .string(value)? = object["phone"] {
            guard value.range(of: "^[0-9a-f]{32}$", options: .regularExpression) != nil else { throw PairingError.invalidResponse }
            phone = value
        } else {
            phone = nil
        }
    }
}

/// `pair` output of an in-place update.
public struct HookPairUpdateResult: Equatable, Sendable {
    public let updated: [String]
    public let thisPhone: Bool?

    public init(object: [String: JSONValue]) throws {
        guard object["paired"] == .bool(true), case let .array(updated)? = object["updated"] else { throw PairingError.invalidResponse }
        self.updated = updated.compactMap { if case let .string(field) = $0 { return field } else { return nil } }
        if case let .bool(value)? = object["thisPhone"] { thisPhone = value } else { thisPhone = nil }
    }
}

/// `pairings --stdin` input.
public struct HookPairingsInput: Equatable, Sendable {
    public let phone: String?
    public let retireProfiles: [String]

    public init(phone: String?, retireProfiles: [String]) {
        self.phone = phone
        self.retireProfiles = retireProfiles
    }

    public init(object: [String: JSONValue]) throws {
        if case let .string(value)? = object["phone"] { phone = value } else { phone = nil }
        var profiles: [String] = []
        if case let .array(values)? = object["retireProfiles"] {
            for case let .string(profile) in values where HostPairing.isValidProfile(profile) { profiles.append(profile) }
        }
        retireProfiles = profiles
    }

    var json: [String: JSONValue] {
        var object: [String: JSONValue] = [:]
        if let phone { object["phone"] = .string(phone) }
        if !retireProfiles.isEmpty { object["retireProfiles"] = .array(retireProfiles.map(JSONValue.string)) }
        return object
    }
}

/// `pairings --retire-profile <p>` output.
public struct HookRetireResult: Equatable, Sendable {
    public let retired: String

    public init(object: [String: JSONValue]) throws {
        guard case let .string(retired)? = object["retired"], HostPairing.isValidProfile(retired) else { throw PairingError.invalidResponse }
        self.retired = retired
    }
}

/// The JSON error form of a failed Hook command (`{"error": code}` on stdout).
public enum HookErrorOutput {
    public static func code(_ object: [String: JSONValue]) -> String? {
        if case let .string(code)? = object["error"], code.range(of: "^[a-z][a-z0-9_]{0,79}$", options: .regularExpression) != nil {
            return code
        }
        return nil
    }
}

/// What one reach of a computer found and did.
public struct HookPairingReach: Equatable, Sendable {
    public let status: HookPairingStatus
    public let paired: Bool
    /// The pairing list; `nil` for a Hook older than tags or when the list could not be read.
    public let report: HostPairingsReport?
}

/// The pairing side of a reach: status, pair (with the phone tag when the Hook knows tags), the in-place update that
/// tags an untagged pairing, and the pairings list and retire (iter-20261130-pairing-replace).
public struct HookPairingFlow: Sendable {
    private let runner: any HookCommandRunner

    public init(runner: any HookCommandRunner) {
        self.runner = runner
    }

    /// The status read never carries the tag: an older Hook rejects unknown fields there.
    public func status(_ target: HookPairingTarget) async throws -> HookPairingStatus {
        try HookPairingStatus(object: try await call(["pairing-status"], target.json))
    }

    public func reach(_ target: HookPairingTarget, phone: String?, liveActivityLines: Bool?, checkOnly: Bool,
                      code: @Sendable () async throws -> String) async throws -> HookPairingReach {
        let status = try await status(target)
        let tag = status.phoneTagged == nil ? nil : phone
        var paired = status.paired
        var afterNewPairing = false
        if !status.paired {
            guard !checkOnly else { return HookPairingReach(status: status, paired: false, report: nil) }
            var input = target.json
            input["code"] = .string(try await code())
            input["liveActivityLines"] = .bool(liveActivityLines ?? false)
            if let tag { input["phone"] = .string(tag) }
            _ = try await call(["pair"], input)
            paired = true
            afterNewPairing = true
        } else if !checkOnly {
            var update = target.json
            var needed = false
            if let liveActivityLines, liveActivityLines != (status.liveActivityLines ?? false) {
                update["liveActivityLines"] = .bool(liveActivityLines)
                needed = true
            }
            if tag != nil, status.phoneTagged == false { needed = true }
            if needed {
                if let tag { update["phone"] = .string(tag) }
                _ = try await call(["pair"], update)
            }
        }
        guard status.phoneTagged != nil else { return HookPairingReach(status: status, paired: paired, report: nil) }
        let report = try? await pairings(target, input: HookPairingsInput(phone: tag, retireProfiles: []), afterNewPairing: afterNewPairing)
        return HookPairingReach(status: status, paired: paired, report: report)
    }

    /// Retires every listed profile (all or nothing) and returns what is left. A Hook error reaches the caller as
    /// `PairingError.hook(code:)`.
    public func retire(_ target: HookPairingTarget, profiles: [String], phone: String?) async throws -> HostPairingsReport {
        try await pairings(target, input: HookPairingsInput(phone: phone, retireProfiles: profiles), afterNewPairing: false)
    }

    private func pairings(_ target: HookPairingTarget, input: HookPairingsInput, afterNewPairing: Bool) async throws -> HostPairingsReport {
        let output = try await call(["pairings", "--stdin"], input.json)
        guard let report = HostPairingsReport.parse(output, hostId: target.hostId, ownProfile: target.profile, afterNewPairing: afterNewPairing) else {
            throw PairingError.invalidResponse
        }
        return report
    }

    private func call(_ command: [String], _ input: [String: JSONValue]) async throws -> [String: JSONValue] {
        let result = try await runner.run(command, input: PairJSON.encode(.object(input)))
        let parsed = PairJSON.parse(result.stdout.trimmingCharacters(in: .whitespacesAndNewlines))?.objectValue
        guard result.exitCode == 0 else {
            if let parsed, let code = HookErrorOutput.code(parsed) { throw PairingError.hook(code: code) }
            let word = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            let code = word.range(of: "^[a-z][a-z0-9_]{0,79}$", options: .regularExpression) != nil ? word : "command_failed"
            throw PairingError.hook(code: code)
        }
        guard let parsed else { throw PairingError.invalidResponse }
        return parsed
    }
}
