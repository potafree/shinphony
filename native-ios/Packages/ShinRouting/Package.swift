// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinRouting",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ShinRouting", targets: ["ShinRouting"])
    ],
    dependencies: [
        .package(path: "../Inventory"),
        .package(path: "../ShinModels"),
    ],
    targets: [
        .target(name: "ShinRouting", dependencies: ["Inventory", "ShinModels"]),
        .testTarget(name: "ShinRoutingTests", dependencies: ["ShinRouting"])
    ]
)
