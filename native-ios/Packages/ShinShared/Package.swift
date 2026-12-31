// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinShared",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinShared", targets: ["ShinShared"])
    ],
    dependencies: [
        .package(path: "../ShinKit")
    ],
    targets: [
        .target(
            name: "ShinSharedShared",
            path: "Sources/ShinShared/Shared",
            sources: ["PrivateNotificationShared.swift", "AttachmentCompression.swift", "VoiceAudio.swift", "TaskActivityShared.swift", "WidgetPulseSnapshot.swift"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "ShinShared",
            dependencies: ["ShinSharedShared", .product(name: "ShinKit", package: "ShinKit")],
            exclude: ["Shared"]
        ),
        .testTarget(name: "ShinSharedTests", dependencies: [
            "ShinShared",
            "ShinSharedShared",
            .product(name: "ShinKit", package: "ShinKit")
        ], swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
