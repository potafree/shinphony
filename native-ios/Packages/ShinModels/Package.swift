// swift-tools-version: 6.0
import PackageDescription

// SP-01 skeleton: Server/session data models and tolerant codecs (stage 2).
// Placeholder only; the owning spike/stage task replaces this file.
let package = Package(
    name: "ShinModels",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ShinModels", targets: ["ShinModels"])
    ],
    dependencies: [
        .package(path: "../ShinKit"),
        .package(path: "../ShinL10n")
    ],
    targets: [
        .target(name: "ShinModels", dependencies: [.product(name: "ShinKit", package: "ShinKit"), .product(name: "ShinL10n", package: "ShinL10n")]),
        .testTarget(name: "ShinModelsTests", dependencies: ["ShinModels", .product(name: "ShinKit", package: "ShinKit"), .product(name: "ShinL10n", package: "ShinL10n")])
    ]
)
