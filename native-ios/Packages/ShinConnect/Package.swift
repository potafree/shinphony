// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinConnect",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinConnect", targets: ["ShinConnect"]),
        .library(name: "ShinConnectTesting", targets: ["ShinConnectTesting"]),
        .library(name: "ShinConnectSSH", targets: ["ShinConnectSSH"])
    ],
    dependencies: [
        .package(path: "../ShinKit"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinSSH"),
        .package(path: "../ShinStore"),
        .package(path: "../ShinTrace")
    ],
    targets: [
        .target(name: "ShinConnect", dependencies: [
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore")
        ]),
        .target(name: "ShinConnectTesting", dependencies: [
            "ShinConnect",
            .product(name: "ShinKit", package: "ShinKit")
        ]),
        .target(name: "ShinConnectSSH", dependencies: [
            "ShinConnect",
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinSSH", package: "ShinSSH")
        ]),
        .testTarget(name: "ShinConnectTests", dependencies: [
            "ShinConnect",
            "ShinConnectTesting",
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinKitTesting", package: "ShinKit"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "ShinTrace", package: "ShinTrace")
        ]),
        .testTarget(name: "ShinConnectSSHTests", dependencies: [
            "ShinConnect",
            "ShinConnectSSH",
            "ShinConnectTesting",
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinKitTesting", package: "ShinKit"),
            .product(name: "ShinSSH", package: "ShinSSH")
        ])
    ]
)
