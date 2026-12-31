// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinTrace",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinTrace", targets: ["ShinTrace"])
    ],
    dependencies: [
        .package(path: "../ShinKit"),
        .package(path: "../ShinStore")
    ],
    targets: [
        .target(name: "ShinTrace", dependencies: [
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinStore", package: "ShinStore")
        ]),
        .testTarget(name: "ShinTraceTests", dependencies: [
            "ShinTrace",
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinKitTesting", package: "ShinKit")
        ])
    ]
)
