// swift-tools-version: 5.9
import PackageDescription

// SP-01 skeleton: Swift wrapper over libghostty-vt (SP-02). No UIKit; testable on the Mac host.
// Placeholder only; the owning spike/stage task replaces this file.
let package = Package(
    name: "TerminalCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TerminalCore", targets: ["TerminalCore"])
    ],
    dependencies: [.package(path: "../GhosttyVT")],
    targets: [
        .target(name: "TerminalCore", dependencies: ["GhosttyVT"]),
        .testTarget(name: "TerminalCoreTests", dependencies: ["TerminalCore"])
    ]
)
