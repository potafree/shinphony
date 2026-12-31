// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinL10n",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinL10n", targets: ["ShinL10n"])
    ],
    targets: [
        .target(name: "ShinL10n", resources: [.process("Resources")]),
        .testTarget(name: "ShinL10nTests", dependencies: ["ShinL10n"])
    ]
)
