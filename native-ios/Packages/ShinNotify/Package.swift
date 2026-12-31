// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinNotify",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ShinNotify", targets: ["ShinNotify"])
    ],
    dependencies: [
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinStore"),
        .package(path: "../Inventory"),
        .package(path: "../ShinShared"),
    ],
    targets: [
        .target(name: "ShinNotify", dependencies: [
            .product(name: "ShinL10n", package: "ShinL10n"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "Inventory", package: "Inventory"),
            .product(name: "ShinShared", package: "ShinShared"),
        ]),
        .testTarget(name: "ShinNotifyTests", dependencies: [
            "ShinNotify",
            .product(name: "ShinL10n", package: "ShinL10n"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "Inventory", package: "Inventory"),
            .product(name: "ShinShared", package: "ShinShared"),
        ])
    ]
)
