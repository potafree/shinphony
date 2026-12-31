// swift-tools-version: 5.9
import PackageDescription

// SP-08: the Rex snapshot bridge (native/rex_snapshot, read-only) for the
// native app. Kept out of Sessions: its ghostty_* calls need GhosttyVT, and
// Sessions also reaches ShinSSH, whose binaryTargets and GhosttyVT's both
// emit include/module.modulemap in one SwiftPM build. Sessions takes the
// converter by injection (RexTerminalDecoder / RexTerminalSource `convert`).
let package = Package(
    name: "RexSnapshot",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "RexSnapshot", targets: ["RexSnapshot"])
    ],
    dependencies: [.package(path: "../GhosttyVT"), .package(path: "../Sessions")],
    targets: [
        .target(name: "RexSnapshot", dependencies: ["CRexSnapshot", "ShinphonyRexSnapshot", "GhosttyVT"]),
        .target(name: "CRexSnapshot"),
        .binaryTarget(
            name: "ShinphonyRexSnapshot",
            path: "../../../native/rex_snapshot/ShinphonyRexSnapshot.xcframework"
        ),
        .testTarget(
            name: "RexSnapshotTests",
            dependencies: ["RexSnapshot", .product(name: "Sessions", package: "Sessions")],
            exclude: ["Fixtures"]
        )
    ]
)
