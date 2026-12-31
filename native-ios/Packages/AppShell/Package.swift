// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AppShell",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "AppShell", targets: ["AppShell"])
    ],
    dependencies: [
        .package(path: "../ShinDesign"),
        .package(path: "../ShinKit"),
        .package(path: "../ShinL10n"),
        .package(path: "../HostRender"),
    ],
    targets: [
        .target(
            name: "AppShell",
            dependencies: [
                .product(name: "ShinDesign", package: "ShinDesign"),
                .product(name: "ShinKit", package: "ShinKit"),
                .product(name: "ShinL10n", package: "ShinL10n"),
            ]
        ),
        .testTarget(name: "AppShellTests", dependencies: [
            "AppShell",
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinDesign", package: "ShinDesign"),
        ]),
        .testTarget(name: "AppShellUIKitTests", dependencies: [
            "AppShell",
            .product(name: "ShinDesign", package: "ShinDesign"),
            .product(name: "ShinL10n", package: "ShinL10n"),
            .product(name: "HostRender", package: "HostRender"),
        ]),
    ]
)
