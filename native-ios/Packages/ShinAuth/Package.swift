// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinAuth",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinAuth", targets: ["ShinAuth"]),
        .library(name: "ShinAuthTesting", targets: ["ShinAuthTesting"])
    ],
    dependencies: [
        .package(path: "../ShinKit"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinStore")
    ],
    targets: [
        .target(
            name: "ShinAuthShared",
            path: "Sources/ShinAuth/Shared",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "ShinAuth",
            dependencies: [
                "ShinAuthShared",
                .product(name: "ShinKit", package: "ShinKit"),
                .product(name: "ShinModels", package: "ShinModels"),
                .product(name: "ShinStore", package: "ShinStore")
            ],
            exclude: ["Shared"]
        ),
        .target(name: "ShinAuthTesting", dependencies: [
            "ShinAuth",
            "ShinAuthShared",
            .product(name: "ShinKit", package: "ShinKit")
        ]),
        .testTarget(name: "ShinAuthTests", dependencies: [
            "ShinAuth",
            "ShinAuthTesting",
            "ShinAuthShared",
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinKitTesting", package: "ShinKit"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore")
        ])
    ]
)
