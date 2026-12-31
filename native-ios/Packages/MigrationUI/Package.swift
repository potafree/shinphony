// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MigrationUI",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "MigrationUI", targets: ["MigrationUI"])
    ],
    dependencies: [
        .package(path: "../AppCore"),
        .package(path: "../HostRender"),
        .package(path: "../ShinDesign"),
        .package(path: "../ShinL10n")
    ],
    targets: [
        .target(name: "MigrationUI", dependencies: [
            .product(name: "AppCore", package: "AppCore"),
            .product(name: "ShinDesign", package: "ShinDesign"),
            .product(name: "ShinL10n", package: "ShinL10n")
        ]),
        .testTarget(name: "MigrationUITests", dependencies: [
            "MigrationUI",
            .product(name: "AppCore", package: "AppCore")
        ]),
        .testTarget(name: "MigrationUIKitTests", dependencies: [
            "MigrationUI",
            .product(name: "AppCore", package: "AppCore"),
            .product(name: "HostRender", package: "HostRender"),
            .product(name: "ShinDesign", package: "ShinDesign"),
            .product(name: "ShinL10n", package: "ShinL10n")
        ])
    ]
)
