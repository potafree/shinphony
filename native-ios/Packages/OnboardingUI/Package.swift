// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OnboardingUI",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "OnboardingUI", targets: ["OnboardingUI"])
    ],
    dependencies: [
        .package(path: "../HostRender"),
        .package(path: "../Inventory"),
        .package(path: "../ShinDesign"),
        .package(path: "../ShinKit"),
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinPairing"),
        .package(path: "../ShinStore")
    ],
    targets: [
        .target(
            name: "OnboardingUI",
            dependencies: [
                .product(name: "ShinDesign", package: "ShinDesign"),
                .product(name: "ShinKit", package: "ShinKit"),
                .product(name: "ShinL10n", package: "ShinL10n"),
                .product(name: "ShinModels", package: "ShinModels"),
                .product(name: "ShinPairing", package: "ShinPairing"),
                .product(name: "ShinStore", package: "ShinStore")
            ]
        ),
        .testTarget(name: "OnboardingUITests", dependencies: [
            "OnboardingUI",
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinPairing", package: "ShinPairing")
        ]),
        .testTarget(name: "OnboardingUIKitTests", dependencies: [
            "OnboardingUI",
            .product(name: "ShinDesign", package: "ShinDesign"),
            .product(name: "ShinL10n", package: "ShinL10n"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinPairing", package: "ShinPairing"),
            .product(name: "HostRender", package: "HostRender"),
            .product(name: "Inventory", package: "Inventory")
        ])
    ]
)
