#!/usr/bin/env bash
# One SwiftPM test graph links both binary targets (GhosttyVT via TerminalCore, CLibssh2 via ShinSSH).
set -euo pipefail
ROOT="${NATIVE_IOS_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
D="$(mktemp -d "${TMPDIR:-/tmp}/link-graph.XXXXXX")"
trap 'rm -rf "${D:?}"' EXIT
mkdir -p "$D/Sources/LinkGraph" "$D/Tests/LinkGraphTests"
cat >"$D/Package.swift" <<SWIFT
// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "LinkGraph",
    platforms: [.iOS(.v17), .macOS(.v14)],
    dependencies: [
        .package(path: "$ROOT/Packages/Sessions"),
        .package(path: "$ROOT/Packages/ShinSSH"),
        .package(path: "$ROOT/Packages/TerminalCore")
    ],
    targets: [
        .target(name: "LinkGraph", dependencies: [
            .product(name: "Sessions", package: "Sessions"),
            .product(name: "ShinSSH", package: "ShinSSH"),
            .product(name: "TerminalCore", package: "TerminalCore")
        ]),
        .testTarget(name: "LinkGraphTests", dependencies: ["LinkGraph"])
    ]
)
SWIFT
cat >"$D/Sources/LinkGraph/LinkGraph.swift" <<'SWIFT'
import Sessions
import ShinSSH
import TerminalCore
public enum LinkGraph {
    public static let session: SSHSession.Type = SSHSession.self
    public static func cursorAfterWriting(_ text: String) throws -> Int {
        let terminal = try Terminal(cols: 20, rows: 2)
        defer { terminal.close() }
        terminal.writeString(text)
        return terminal.cursorX
    }
}
SWIFT
cat >"$D/Tests/LinkGraphTests/LinkGraphTests.swift" <<'SWIFT'
import XCTest
import LinkGraph
final class LinkGraphTests: XCTestCase {
    func testShinSSHSessionsAndTerminalCoreLinkInOneGraph() throws {
        XCTAssertEqual(String(describing: LinkGraph.session), "SSHSession")
        XCTAssertEqual(try LinkGraph.cursorAfterWriting("linked"), 6)
    }
}
SWIFT
start=$(date +%s)
(cd "$D" && swift test) >"$D/test.log" 2>&1 || { tail -30 "$D/test.log" >&2; exit 1; }
grep -E "Executed [0-9]+ tests?, with" "$D/test.log" | tail -1
echo "link-graph: $(( $(date +%s) - start )) s"
