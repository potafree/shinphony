// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinMosh",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinMosh", targets: ["ShinMosh"])
    ],
    dependencies: [
        .package(path: "../ShinKit")
    ],
    targets: [
        .target(
            name: "ShinMosh",
            dependencies: [
                .product(name: "ShinKit", package: "ShinKit")
            ]
        ),
        .testTarget(
            name: "ShinMoshTests",
            dependencies: [
                "ShinMosh",
                .product(name: "ShinKit", package: "ShinKit"),
                .product(name: "ShinKitTesting", package: "ShinKit")
            ]
        )
    ]
)
