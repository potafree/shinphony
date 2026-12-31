// swift-tools-version: 6.0
import PackageDescription

/// NR-66: the app-side logic of the two extensions (Live Activity follow / restore / start-token sync, the
/// private-notification facade) and host tests of the widget's own `ContentState`. The extension targets
/// themselves are in ../targets.yml and compile the Flutter build's sources as they are.
let package = Package(
    name: "ShinExtensions",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ShinExtensions", targets: ["ShinExtensions"])
    ],
    dependencies: [
        .package(path: "../../Packages/ShinModels"),
        .package(path: "../../Packages/ShinStore"),
        .package(path: "../../Packages/ShinNotify"),
        .package(path: "../../Packages/ShinShared"),
        .package(path: "../../Packages/ShinRouting"),
        .package(path: "../../Packages/ShinHcFormat"),
    ],
    targets: [
        .target(name: "ShinExtensions", dependencies: [
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "ShinNotify", package: "ShinNotify"),
            .product(name: "ShinShared", package: "ShinShared"),
        ]),
        /// ActivityKit marks `ActivityAttributes` unavailable on macOS. This one-protocol stand-in lets the host
        /// compile the widget's unchanged TaskActivityAttributes.swift; iOS builds use the real framework.
        .target(name: "ActivityKit", path: "Sources/ActivityKitHostShim"),
        .target(name: "HcSurfaceFormat", dependencies: [
            .product(name: "ShinHcFormat", package: "ShinHcFormat")
        ]),
        .target(
            name: "TaskActivityModel",
            dependencies: [.target(name: "ActivityKit", condition: .when(platforms: [.macOS])), "HcSurfaceFormat"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(name: "NotificationServiceModel", dependencies: ["HcSurfaceFormat"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "NotificationServiceModelTests", dependencies: ["NotificationServiceModel"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ShinExtensionsTests", dependencies: [
            "ShinExtensions",
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "ShinNotify", package: "ShinNotify"),
        ]),
        .testTarget(name: "TaskActivityModelTests", dependencies: [
            "TaskActivityModel",
            .product(name: "ShinRouting", package: "ShinRouting"),
        ], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
