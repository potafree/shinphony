import Foundation
import ShinModels

public struct HerdrSpace: Equatable, Sendable {
    public var id: String
    public var name: String
    public var live: Int

    public init(id: String, name: String, live: Int = 0) {
        self.id = id
        self.name = name
        self.live = live
    }
}

public enum HerdrSpaceKind: Equatable, Sendable {
    case existing
    case create
    case none
}

public struct HerdrSpaceChoice: Equatable, Sendable {
    public var kind: HerdrSpaceKind
    public var space: HerdrSpace?

    public init(kind: HerdrSpaceKind, space: HerdrSpace? = nil) {
        self.kind = kind
        self.space = space
    }

    public static func existing(_ space: HerdrSpace) -> HerdrSpaceChoice {
        HerdrSpaceChoice(kind: .existing, space: space)
    }

    public static let create = HerdrSpaceChoice(kind: .create)
    public static let none = HerdrSpaceChoice(kind: .none)
}

public enum HerdrSpaces {
    public static let maxName = 64

    public static func of(_ sessions: [RemoteSessionTarget]) -> [HerdrSpace] {
        var names: [String: String] = [:]
        var live: [String: Int] = [:]
        for target in sessions {
            guard target.manager == .hc, !target.isHcFinished, let id = target.hcSpaceId else { continue }
            live[id, default: 0] += 1
            if names[id] == nil, let name = target.hcSpace, !name.isEmpty {
                names[id] = name
            }
        }
        return names
            .map { HerdrSpace(id: $0.key, name: $0.value, live: live[$0.key] ?? 0) }
            .sorted {
                let a = $0.name.lowercased(), b = $1.name.lowercased()
                return a != b ? a < b : $0.id < $1.id
            }
    }

    public static func folderName(_ directory: String, _ sessionName: String) -> String {
        var path = directory.trimmingCharacters(in: .whitespaces)
        while path.count > 1, path.hasSuffix("/") || path.hasSuffix("\\") {
            path.removeLast()
        }
        let parts = path.split(whereSeparator: { $0 == "/" || $0 == "\\" })
        guard !path.isEmpty, !matchesPattern(path, #"^(~|/root|/(Users|home)/[^/]+|[A-Za-z]:\\Users\\[^\\]+)$"#),
              !parts.isEmpty
        else { return sessionName }
        let folder = String(parts.last!)
        guard !matchesPattern(folder, "^[A-Za-z]:$") else { return sessionName }
        return folder.count <= maxName ? folder : String(folder.prefix(maxName))
    }

    public static func defaultFor(_ spaces: [HerdrSpace], _ folder: String) -> HerdrSpaceChoice {
        func busiest(_ matches: [HerdrSpace]) -> HerdrSpace? {
            matches.reduce(nil) { best, space in
                guard let best else { return space }
                return space.live > best.live ? space : best
            }
        }
        let lower = folder.lowercased()
        let match = busiest(spaces.filter { $0.name == folder })
            ?? busiest(spaces.filter { $0.name.lowercased() == lower })
        guard let match else { return .create }
        return .existing(match)
    }

    public static func offersNewSpace(_ spaces: [HerdrSpace], _ folder: String) -> Bool {
        !spaces.contains { $0.name == folder }
    }

    public static func newId(
        _ prefix: String,
        randomBytes: (Int) -> [UInt8] = { count in
            (0..<count).map { _ in UInt8.random(in: 0...255) }
        }
    ) -> String {
        prefix + randomBytes(16).map { String(format: "%02x", $0) }.joined()
    }
}
