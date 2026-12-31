// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AppCore",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "AppCore", targets: ["AppCore"]),
        .library(name: "AppCoreTesting", targets: ["AppCoreTesting"])
    ],
    dependencies: [
        .package(path: "../ShinKit"),
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinStore"),
        .package(path: "../ShinConnect"),
        .package(path: "../Sessions"),
        .package(path: "../Inventory"),
        .package(path: "../ShinTrace")
    ],
    targets: [
        .target(name: "AppCore", dependencies: [
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinL10n", package: "ShinL10n"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "ShinConnect", package: "ShinConnect"),
            .product(name: "Sessions", package: "Sessions"),
            .product(name: "Inventory", package: "Inventory"),
            .product(name: "ShinTrace", package: "ShinTrace")
        ]),
        .target(name: "AppCoreTesting", dependencies: [
            "AppCore",
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinConnect", package: "ShinConnect")
        ]),
        .testTarget(name: "AppCoreTests", dependencies: [
            "AppCore",
            "AppCoreTesting",
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinKitTesting", package: "ShinKit"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "ShinConnect", package: "ShinConnect"),
            .product(name: "ShinConnectTesting", package: "ShinConnect"),
            .product(name: "Sessions", package: "Sessions"),
            .product(name: "Inventory", package: "Inventory"),
            .product(name: "ShinTrace", package: "ShinTrace")
        ])
    ]
)
