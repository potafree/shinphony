import FilesUI
import Foundation
import ShinConnect
import ShinFiles
import ShinModels
import ShinStore

/// The directory picker's backend over exec on a POSIX computer: `pwd -P` for the canonical path and one shell
/// loop that prints each entry's kind and name. ShinConnect's chain has no SFTP client yet.
public struct ExecDirectoryBackend: RemoteDirectoryBackend {
    public typealias Run = @Sendable (String) async throws -> String

    public struct Failed: Error, Equatable, Sendable {}

    private let run: Run

    public init(run: @escaping Run) {
        self.run = run
    }

    public static func over(_ connection: any ChainConnection) -> ExecDirectoryBackend {
        ExecDirectoryBackend { command in
            let result = try await ChainExec.run(command, on: connection, limit: 1024 * 1024)
            guard result.status == 0 else { throw Failed() }
            return result.output
        }
    }

    public func realPath(_ path: String) async throws -> String {
        let output = try await run("cd -- \(PosixShell.quote(path)) && pwd -P")
        let line = output.split(separator: "\n").last.map(String.init) ?? ""
        guard line.hasPrefix("/") else { throw Failed() }
        return line
    }

    public func listRaw(_ path: String) async throws -> [RawDirectoryEntry] {
        let command = """
        cd -- \(PosixShell.quote(path)) || exit 1
        for f in * .[!.]* ..?*; do
          [ -e "$f" ] || [ -L "$f" ] || continue
          if [ -L "$f" ]; then k=l; elif [ -d "$f" ]; then k=d; elif [ -f "$f" ]; then k=f; else k=o; fi
          printf '%s\\t%s\\n' "$k" "$f"
        done
        """
        return try await run(command).split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            let kind: RemoteEntryKind
            switch parts[0] {
            case "d": kind = .directory
            case "f": kind = .file
            case "l": kind = .symlink
            default: kind = .other
            }
            return RawDirectoryEntry(name: String(parts[1]), kind: kind)
        }
    }

    /// The picker's server for one computer.
    public func server(id: String) -> DirectoryPickerServer {
        let lister = DirectoryLister(backend: self)
        return DirectoryPickerServer(
            id: id,
            list: { path, hidden in try await lister.load(path, includeHidden: hidden) },
            realPath: { path in try await self.realPath(path) })
    }
}

/// The picker's recent roots in U17 `shinphony.filesRootHistory.v1`, shared with Files.
public struct DefaultsDirectoryRecents: DirectoryPickerRecentsStore {
    private let defaults: DefaultsStore

    public init(defaults: DefaultsStore) {
        self.defaults = defaults
    }

    public func loadHistory() async -> FilesRootHistory {
        guard case let .ok(value) = await defaults.read(DefaultsKeys.filesRootHistory) else { return FilesRootHistory() }
        return value
    }

    public func saveHistory(_ history: FilesRootHistory) async {
        let receipt = await defaults.migrationRead().receipt
        try? await defaults.write(history.normalized(), to: DefaultsKeys.filesRootHistory, receipt: receipt)
    }
}
