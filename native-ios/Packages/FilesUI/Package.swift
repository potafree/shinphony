// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "FilesUI",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "FilesUI", targets: ["FilesUI"])
    ],
    dependencies: [
        .package(path: "../HostRender"),
        .package(path: "../ShinDesign"),
        .package(path: "../ShinFiles"),
        .package(path: "../ShinL10n"),
        .package(path: "../ShinMarkdown"),
        .package(path: "../ShinModels")
    ],
    targets: [
        .target(name: "FilesUI", dependencies: ["ShinDesign", "ShinFiles", "ShinL10n", "ShinMarkdown", "ShinModels"]),
        .testTarget(name: "FilesUITests", dependencies: ["FilesUI", "ShinDesign", "ShinFiles", "ShinModels"]),
        .testTarget(name: "FilesUIKitTests", dependencies: ["FilesUI", "HostRender", "ShinDesign", "ShinFiles", "ShinL10n", "ShinMarkdown", "ShinModels"])
    ]
)
