// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinPlatform",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinPlatform", targets: ["ShinPlatform"])
    ],
    dependencies: [
        .package(path: "../ShinKit")
    ],
    targets: [
        .target(name: "ShinPlatform", dependencies: [.product(name: "ShinKit", package: "ShinKit")]),
        .testTarget(name: "ShinPlatformTests", dependencies: ["ShinPlatform"])
    ]
)
