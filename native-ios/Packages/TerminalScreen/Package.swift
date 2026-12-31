// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TerminalScreen",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "TerminalScreen", targets: ["TerminalScreen"])
    ],
    dependencies: [
        .package(path: "../AppCore"),
        .package(path: "../ShinHcFormat"),
        .package(path: "../HostRender"),
        .package(path: "../Sessions"),
        .package(path: "../ShinDesign"),
        .package(path: "../ShinFiles"),
        .package(path: "../ShinKit"),
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinStore"),
        .package(path: "../ShinVoice"),
        .package(path: "../TerminalCore"),
        .package(path: "../TerminalRenderer"),
        .package(path: "../TerminalUI")
    ],
    targets: [
        .target(name: "TerminalScreen", dependencies: [
            .product(name: "AppCore", package: "AppCore"),
            .product(name: "ShinHcFormat", package: "ShinHcFormat"),
            .product(name: "Sessions", package: "Sessions"),
            .product(name: "ShinDesign", package: "ShinDesign"),
            .product(name: "ShinFiles", package: "ShinFiles"),
            .product(name: "ShinKit", package: "ShinKit"),
            .product(name: "ShinL10n", package: "ShinL10n"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinStore", package: "ShinStore"),
            .product(name: "ShinVoice", package: "ShinVoice"),
            .product(name: "TerminalCore", package: "TerminalCore"),
            .product(name: "TerminalRenderer", package: "TerminalRenderer"),
            .product(name: "TerminalUI", package: "TerminalUI")
        ]),
        .testTarget(name: "TerminalScreenTests", dependencies: [
            "TerminalScreen",
            .product(name: "AppCore", package: "AppCore"),
            .product(name: "AppCoreTesting", package: "AppCore"),
            .product(name: "Sessions", package: "Sessions"),
            .product(name: "ShinFiles", package: "ShinFiles"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "TerminalCore", package: "TerminalCore"),
            .product(name: "TerminalUI", package: "TerminalUI")
        ]),
        .testTarget(name: "TerminalScreenUIKitTests", dependencies: [
            "TerminalScreen",
            .product(name: "AppCore", package: "AppCore"),
            .product(name: "AppCoreTesting", package: "AppCore"),
            .product(name: "HostRender", package: "HostRender"),
            .product(name: "Sessions", package: "Sessions"),
            .product(name: "ShinDesign", package: "ShinDesign"),
            .product(name: "ShinFiles", package: "ShinFiles"),
            .product(name: "ShinL10n", package: "ShinL10n"),
            .product(name: "ShinModels", package: "ShinModels"),
            .product(name: "ShinVoice", package: "ShinVoice"),
            .product(name: "TerminalCore", package: "TerminalCore"),
            .product(name: "TerminalRenderer", package: "TerminalRenderer"),
            .product(name: "TerminalUI", package: "TerminalUI")
        ])
    ]
)
