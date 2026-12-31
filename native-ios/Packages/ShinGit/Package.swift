// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinGit",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinGit", targets: ["ShinGit"])
    ],
    dependencies: [
        .package(path: "../ShinModels"),
        .package(path: "../Sessions")
    ],
    targets: [
        .target(name: "ShinGit", dependencies: ["ShinModels", "Sessions"]),
        .testTarget(name: "ShinGitTests", dependencies: ["ShinGit", "ShinModels", "Sessions"])
    ]
)
