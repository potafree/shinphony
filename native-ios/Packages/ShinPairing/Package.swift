// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinPairing",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinPairing", targets: ["ShinPairing"])
    ],
    dependencies: [
        .package(path: "../ShinKit"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinStore"),
        .package(path: "../ShinAuth"),
        .package(path: "../ShinConnect")
    ],
    targets: [
        .target(name: "ShinPairing", dependencies: [
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "ShinAuth", package: "ShinAuth"),
            .product(name: "ShinConnect", package: "ShinConnect")
        ]),
        .testTarget(name: "ShinPairingTests", dependencies: [
            "ShinPairing",
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinKitTesting", package: "ShinKit"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "ShinAuth", package: "ShinAuth"),
            .product(name: "ShinAuthTesting", package: "ShinAuth"),
            .product(name: "ShinConnect", package: "ShinConnect"),
            .product(name: "ShinConnectTesting", package: "ShinConnect")
        ])
    ]
)
