// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ServerUI",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ServerUI", targets: ["ServerUI"])
    ],
    dependencies: [
        .package(path: "../ShinDesign"),
        .package(path: "../ShinKit"),
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinConnect"),
        .package(path: "../ShinStore"),
        .package(path: "../HostRender"),
    ],
    targets: [
        .target(
            name: "ServerUI",
            dependencies: [
                .product(name: "ShinDesign", package: "ShinDesign"),
                .product(name: "ShinKit", package: "ShinKit"),
                .product(name: "ShinL10n", package: "ShinL10n"),
                .product(name: "ShinModels", package: "ShinModels"),
                .product(name: "ShinConnect", package: "ShinConnect"),
                .product(name: "ShinStore", package: "ShinStore"),
            ]
        ),
        .testTarget(name: "ServerUITests", dependencies: [
            "ServerUI",
            .product(name: "ShinDesign", package: "ShinDesign"),
            .product(name: "HostRender", package: "HostRender"),
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinKitTesting", package: "ShinKit"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinConnect", package: "ShinConnect"),
            .product(name: "ShinStore", package: "ShinStore"),
        ]),
        .testTarget(name: "ServerUIKitTests", dependencies: [
            "ServerUI",
            .product(name: "ShinDesign", package: "ShinDesign"),
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinKitTesting", package: "ShinKit"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinConnect", package: "ShinConnect"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "ShinL10n", package: "ShinL10n"),
            .product(name: "HostRender", package: "HostRender"),
        ]),
    ]
)
