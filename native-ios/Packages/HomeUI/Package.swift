// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HomeUI",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "HomeUI", targets: ["HomeUI"])
    ],
    dependencies: [
        .package(path: "../AppCore"),
        .package(path: "../ShinHcFormat"),
        .package(path: "../FilesUI"),
        .package(path: "../HostRender"),
        .package(path: "../Inventory"),
        .package(path: "../Sessions"),
        .package(path: "../ShinDesign"),
        .package(path: "../ShinKit"),
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels")
    ],
    targets: [
        .target(name: "HomeUI", dependencies: ["AppCore", "ShinHcFormat", "FilesUI", "Inventory", "Sessions", "ShinDesign", "ShinKit", "ShinL10n", "ShinModels"]),
        .testTarget(name: "HomeUITests", dependencies: ["HomeUI", "Inventory", "Sessions", "ShinModels"]),
        .testTarget(name: "HomeUIKitTests", dependencies: ["HomeUI", "AppCore", "HostRender", "Inventory", "Sessions", "ShinDesign", "ShinL10n", "ShinModels"])
    ]
)
