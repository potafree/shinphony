// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinVoice",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinVoice", targets: ["ShinVoice"])
    ],
    dependencies: [
        .package(path: "../ShinKit"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinShared")
    ],
    targets: [
        .target(name: "ShinVoice", dependencies: [
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinShared", package: "ShinShared")
        ]),
        .testTarget(name: "ShinVoiceTests", dependencies: ["ShinVoice", "ShinModels", "ShinShared"])
    ]
)
