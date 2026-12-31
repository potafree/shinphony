// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ScreenUI",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ScreenUI", targets: ["ScreenUI"])
    ],
    dependencies: [
        .package(path: "../HostRender"),
        .package(path: "../../../apple/RemoteScreen"),
        .package(path: "../ShinDesign"),
        .package(path: "../ShinKit"),
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels")
    ],
    targets: [
        .target(
            name: "ScreenUI",
            dependencies: [
                .product(name: "ShinphonyRemoteScreen", package: "RemoteScreen"),
                "ShinDesign",
                "ShinKit",
                "ShinL10n",
                "ShinModels"
            ]
        ),
        .testTarget(name: "ScreenUITests", dependencies: [
            "ScreenUI",
            .product(name: "ShinphonyRemoteScreen", package: "RemoteScreen"),
            .product(name: "ShinKitTesting", package: "ShinKit"),
            "ShinModels"
        ]),
        .testTarget(name: "ScreenUIKitTests", dependencies: [
            "ScreenUI",
            "HostRender",
            "ShinDesign",
            "ShinKit",
            .product(name: "ShinKitTesting", package: "ShinKit"),
            "ShinL10n",
            "ShinModels",
            .product(name: "ShinphonyRemoteScreen", package: "RemoteScreen")
        ])
    ]
)
