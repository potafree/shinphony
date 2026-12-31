// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NotifyUI",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "NotifyUI", targets: ["NotifyUI"])
    ],
    dependencies: [
        .package(path: "../ShinDesign"),
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinNotify"),
        .package(path: "../ShinRouting"),
        .package(path: "../Inventory"),
        .package(path: "../HostRender"),
    ],
    targets: [
        .target(
            name: "NotifyUI",
            dependencies: [
                .product(name: "ShinDesign", package: "ShinDesign"),
                .product(name: "ShinL10n", package: "ShinL10n"),
                .product(name: "ShinModels", package: "ShinModels"),
                .product(name: "ShinNotify", package: "ShinNotify"),
                .product(name: "ShinRouting", package: "ShinRouting"),
                .product(name: "Inventory", package: "Inventory"),
            ]
        ),
        .testTarget(name: "NotifyUITests", dependencies: ["NotifyUI"]),
        .testTarget(name: "NotifyUIKitTests", dependencies: [
            "NotifyUI",
            .product(name: "ShinDesign", package: "ShinDesign"),
            .product(name: "ShinL10n", package: "ShinL10n"),
            .product(name: "HostRender", package: "HostRender"),
        ]),
    ]
)
