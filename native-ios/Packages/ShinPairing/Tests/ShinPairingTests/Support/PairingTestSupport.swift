import Foundation
import ShinModels
import ShinStore
@testable import ShinPairing

enum Fixtures {
    static let repoRoot: URL = {
        var url = URL(fileURLWithPath: #filePath)
        while url.path != "/" {
            url.deleteLastPathComponent()
            if FileManager.default.fileExists(atPath: url.appendingPathComponent("fixtures/pairings").path) {
                return url
            }
        }
        fatalError("repository root with fixtures/pairings not found")
    }()

    static let pairingsDir = repoRoot.appendingPathComponent("fixtures/pairings")

    static func text(_ relative: String) throws -> String {
        try String(contentsOf: repoRoot.appendingPathComponent(relative), encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func pairing(_ name: String) throws -> String {
        try text("fixtures/pairings/\(name)")
    }

    static func object(_ relative: String) throws -> [String: JSONValue] {
        guard let object = try JSONValue(parsingJSON: text(relative)).objectValue else {
            throw PairingError.invalidResponse
        }
        return object
    }

    static func pairingObject(_ name: String) throws -> [String: JSONValue] {
        try object("fixtures/pairings/\(name)")
    }

    static var schema: [String: JSONValue] {
        get throws { try pairingObject("schema/pairings-v1.schema.json") }
    }
}

/// The subset of JSON Schema the pairings contract uses: $ref, oneOf, const, enum, type, pattern, required,
/// additionalProperties: false, properties, items.
struct SchemaValidator {
    let schema: [String: JSONValue]

    func errors(_ value: JSONValue, def: String) -> [String] {
        validate(value, ["$ref": .string("#/$defs/\(def)")], at: "$")
    }

    func satisfies(_ value: JSONValue, _ def: String) -> Bool {
        errors(value, def: def).isEmpty
    }

    func pattern(_ def: String) -> String {
        guard case let .string(pattern) = schema["$defs"]?.objectValue?[def]?.objectValue?["pattern"] else { return "^$" }
        return pattern
    }

    private func validate(_ value: JSONValue, _ rule: [String: JSONValue], at: String) -> [String] {
        if case let .string(ref) = rule["$ref"] {
            let name = String(ref.split(separator: "/").last ?? "")
            guard let target = schema["$defs"]?.objectValue?[name]?.objectValue else { return ["\(at): no def \(name)"] }
            return validate(value, target, at: at)
        }
        if case let .array(options) = rule["oneOf"] {
            let matching = options.filter { validate(value, $0.objectValue ?? [:], at: at).isEmpty }.count
            return matching == 1 ? [] : ["\(at): matches \(matching) of oneOf"]
        }
        if let constant = rule["const"], constant != value { return ["\(at): not const"] }
        if case let .array(options) = rule["enum"], !options.contains(value) { return ["\(at): not in enum"] }
        let typeOK: Bool
        switch rule["type"] {
        case .string("object")?: if case .object = value { typeOK = true } else { typeOK = false }
        case .string("string")?: if case .string = value { typeOK = true } else { typeOK = false }
        case .string("boolean")?: if case .bool = value { typeOK = true } else { typeOK = false }
        case .string("array")?: if case .array = value { typeOK = true } else { typeOK = false }
        case .string("null")?: typeOK = value == .null
        default: typeOK = true
        }
        guard typeOK else { return ["\(at): wrong type"] }
        var errors: [String] = []
        if case let .string(pattern) = rule["pattern"], case let .string(text) = value,
           text.range(of: pattern, options: .regularExpression) == nil {
            errors.append("\(at): \(text) !~ \(pattern)")
        }
        if case let .object(fields) = value {
            let properties = rule["properties"]?.objectValue ?? [:]
            if case let .array(required) = rule["required"] {
                for case let .string(key) in required where fields[key] == nil {
                    errors.append("\(at).\(key): required")
                }
            }
            for (key, field) in fields {
                if let property = properties[key]?.objectValue {
                    errors += validate(field, property, at: "\(at).\(key)")
                } else if rule["additionalProperties"] == .bool(false) {
                    errors.append("\(at).\(key): not allowed")
                }
            }
        }
        if case let .array(items) = value, let itemRule = rule["items"]?.objectValue {
            for (index, item) in items.enumerated() {
                errors += validate(item, itemRule, at: "\(at)[\(index)]")
            }
        }
        return errors
    }
}

/// The Keychain as the tag sees it: one value that outlives the app's preferences.
actor MemoryPhoneSecretStore: PhoneSecretStore {
    var value: String?
    private(set) var writes = 0

    init(value: String? = nil) {
        self.value = value
    }

    func read() async throws -> String? { value }

    func write(_ value: String) async throws {
        writes += 1
        self.value = value
    }
}

/// A relay mailbox that records every body and can lose one reply.
actor FakePairingTransport: PairingTransport {
    struct LostReply: Error {}

    private(set) var sent: [[String: JSONValue]] = []
    private(set) var paths: [String] = []
    var loseNextReply = false
    var reply: (@Sendable ([String: JSONValue]) -> [String: JSONValue])?
    private let forbidden: String?

    init(forbidden: String? = nil) {
        self.forbidden = forbidden
    }

    func loseReply() { loseNextReply = true }

    func setReply(_ reply: @escaping @Sendable ([String: JSONValue]) -> [String: JSONValue]) {
        self.reply = reply
    }

    func post(_ path: String, auth: String?, body: [String: JSONValue]) async throws -> [String: JSONValue] {
        let text = try JSONValue.object(body).jsonString()
        if let forbidden, text.contains(forbidden) { throw PairingError.invalidResponse }
        sent.append(body)
        paths.append(path)
        if loseNextReply {
            loseNextReply = false
            throw LostReply()
        }
        return reply?(body) ?? [:]
    }
}

/// A Hook that answers the pairing commands; `phoneTagged` nil is a Hook older than tags.
actor FakeHookRunner: HookCommandRunner {
    var phoneTagged: Bool?
    var paired = false
    var isPrivate = true
    var liveActivityLines = false
    var listed: [JSONValue] = []
    var pairingsFail = false
    var pairingsFailOnStdout = false
    var statusOverride: String?
    var pairingsOutputOverride: String?
    private(set) var calls: [(command: [String], input: [String: JSONValue]?)] = []

    func configure(_ change: @Sendable (isolated FakeHookRunner) -> Void) {
        change(self)
    }

    func inputs(_ command: String) -> [[String: JSONValue]] {
        calls.filter { $0.command.first == command }.compactMap(\.input)
    }

    var commands: [String] { calls.compactMap(\.command.first) }

    func run(_ command: [String], input: String?) async throws -> HookCommandResult {
        let body = try input.map { try JSONValue(parsingJSON: $0).objectValue ?? [:] }
        calls.append((command, body))
        switch command.first {
        case "pairing-status":
            if let statusOverride { return HookCommandResult(exitCode: 0, stdout: statusOverride, stderr: "") }
            var out: [String: JSONValue] = ["paired": .bool(paired), "e2eSupported": .bool(true)]
            if paired {
                out["private"] = .bool(isPrivate)
                out["liveActivityLines"] = .bool(liveActivityLines)
            }
            if let phoneTagged { out["phoneTagged"] = .bool(paired && phoneTagged) }
            return HookCommandResult(exitCode: 0, stdout: try JSONValue.object(out).jsonString(), stderr: "")
        case "pair":
            if body?["code"] != nil { paired = true }
            if case let .bool(lines)? = body?["liveActivityLines"] { liveActivityLines = lines }
            let out: [String: JSONValue] = ["paired": .bool(true), "private": .bool(isPrivate),
                                            "liveActivityLines": .bool(liveActivityLines), "updated": .array([])]
            return HookCommandResult(exitCode: 0, stdout: try JSONValue.object(out).jsonString(), stderr: "")
        case "pairings":
            guard phoneTagged != nil else { return HookCommandResult(exitCode: 2, stdout: "", stderr: "unknown_command") }
            if pairingsFail {
                return pairingsFailOnStdout
                    ? HookCommandResult(exitCode: 1, stdout: #"{"error":"unknown_profile"}"#, stderr: "")
                    : HookCommandResult(exitCode: 1, stdout: "", stderr: "unknown_profile")
            }
            if let pairingsOutputOverride { return HookCommandResult(exitCode: 0, stdout: pairingsOutputOverride, stderr: "") }
            var retire: [JSONValue] = []
            if case let .array(profiles)? = body?["retireProfiles"] { retire = profiles }
            listed = listed.filter { !retire.contains($0.objectValue?["profile"] ?? .null) }
            let out: [String: JSONValue] = ["pairings": .array(listed), "retired": .array(retire)]
            return HookCommandResult(exitCode: 0, stdout: try JSONValue.object(out).jsonString(), stderr: "")
        default:
            return HookCommandResult(exitCode: 2, stdout: "", stderr: "unknown_command")
        }
    }
}

func listedPairing(_ profile: String, thisPhone: JSONValue = .string("unknown"), isPrivate: Bool = false,
                   lastCode: String? = "accepted", lane: String = "production",
                   lastAt: String = "2026-11-29T21:30:00Z") -> JSONValue {
    .object([
        "profile": .string(profile),
        "lane": .string(lane),
        "private": .bool(isPrivate),
        "created": .string("2026-10-12T08:00:00Z"),
        "last": lastCode.map { .object(["code": .string($0), "at": .string(lastAt)]) } ?? .null,
        "thisPhone": thisPhone,
    ])
}

let phoneHex = "0123456789abcdef0123456789abcdef"

func iso(_ text: String) -> Date {
    ISO8601DateFormatter().date(from: text)!
}
