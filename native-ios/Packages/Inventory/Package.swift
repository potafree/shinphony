// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Inventory",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "Inventory", targets: ["Inventory"])
    ],
    dependencies: [
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels"),
    ],
    targets: [
        .target(name: "Inventory", dependencies: [
            .product(name: "ShinL10n", package: "ShinL10n"),
            "ShinModels",
        ]),
        .testTarget(name: "InventoryTests", dependencies: ["Inventory", .product(name: "ShinL10n", package: "ShinL10n")])
    ]
)
