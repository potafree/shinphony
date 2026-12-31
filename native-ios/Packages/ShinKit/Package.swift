// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinKit",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinKit", targets: ["ShinKit"]),
        .library(name: "ShinKitTesting", targets: ["ShinKitTesting"])
    ],
    targets: [
        .target(name: "ShinKit"),
        .target(name: "ShinKitTesting", dependencies: ["ShinKit"]),
        .testTarget(name: "ShinKitTests", dependencies: ["ShinKit", "ShinKitTesting"])
    ]
)
