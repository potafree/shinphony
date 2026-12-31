// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinStore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ShinStore", targets: ["ShinStore"])
    ],
    dependencies: [
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels")
    ],
    targets: [
        .target(name: "ShinStore", dependencies: ["ShinL10n", "ShinModels"]),
        .testTarget(name: "ShinStoreTests", dependencies: ["ShinStore", "ShinL10n", "ShinModels"])
    ]
)
