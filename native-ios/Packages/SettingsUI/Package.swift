// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SettingsUI",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "SettingsUI", targets: ["SettingsUI"])
    ],
    dependencies: [
        .package(path: "../HostRender"),
        .package(path: "../ShinAuth"),
        .package(path: "../ShinDesign"),
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinNotify"),
        .package(path: "../ShinPairing"),
        .package(path: "../ShinPlatform"),
        .package(path: "../ShinStore"),
        .package(path: "../ShinTrace"),
        .package(path: "../ShinVoice")
    ],
    targets: [
        .target(
            name: "SettingsUI",
            dependencies: ["ShinAuth", "ShinDesign", "ShinL10n", "ShinModels", "ShinNotify", "ShinPairing", "ShinPlatform", "ShinStore", "ShinTrace", "ShinVoice"],
            resources: [.process("General/Licences/licences.json")]
        ),
        .testTarget(name: "SettingsUITests", dependencies: ["SettingsUI", "ShinAuth", "ShinL10n", "ShinModels", "ShinNotify", "ShinPairing", "ShinPlatform", "ShinStore", "ShinTrace"]),
        .testTarget(name: "SettingsUIKitTests", dependencies: ["SettingsUI", "HostRender", "ShinAuth", "ShinDesign", "ShinL10n", "ShinModels", "ShinNotify", "ShinPairing", "ShinPlatform", "ShinStore", "ShinTrace"])
    ]
)
