// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GitUI",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "GitUI", targets: ["GitUI"])
    ],
    dependencies: [
        .package(path: "../HostRender"),
        .package(path: "../ShinDesign"),
        .package(path: "../ShinGit"),
        .package(path: "../ShinL10n")
    ],
    targets: [
        .target(name: "GitUI", dependencies: ["ShinDesign", "ShinGit", "ShinL10n"]),
        .testTarget(name: "GitUITests", dependencies: ["GitUI", "ShinGit"]),
        .testTarget(name: "GitUIUIKitTests", dependencies: ["GitUI", "HostRender", "ShinDesign", "ShinGit", "ShinL10n"])
    ]
)
