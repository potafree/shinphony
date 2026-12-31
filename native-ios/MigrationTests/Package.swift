// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MigrationHarness",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "MigrationHarness", targets: ["MigrationHarness"])
    ],
    dependencies: [
        .package(path: "../Packages/AppCore"),
        .package(path: "../Packages/ShinModels"),
        .package(path: "../Packages/ShinStore"),
        .package(path: "../Packages/SettingsUI"),
        .package(path: "../App/Wiring")
    ],
    targets: [
        .target(name: "MigrationHarness", dependencies: []),
        .testTarget(name: "MigrationHarnessTests", dependencies: [
            "MigrationHarness",
            .product(name: "AppCore", package: "AppCore"),
            .product(name: "AppWiring", package: "Wiring"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "SettingsUI", package: "SettingsUI")
        ])
    ]
)
