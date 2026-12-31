// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinFiles",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinFiles", targets: ["ShinFiles"]),
        .library(name: "ShinFilesSSH", targets: ["ShinFilesSSH"])
    ],
    dependencies: [
        .package(path: "../ShinL10n"),
        .package(path: "../ShinSSH"),
        .package(path: "../ShinShared")
    ],
    targets: [
        .target(name: "ShinFiles", dependencies: [
            "ShinVideoTranscoder",
            .product(name: "ShinL10n", package: "ShinL10n"),
            .product(name: "ShinShared", package: "ShinShared")
        ]),
        // The AVFoundation transcoder is the ios/Runner Swift 5 code; as a
        // Swift 6 target its WMO release build crashes the frontend
        // (ModularizationError in SIL deserialization), so it stays v5 like
        // ShinSharedShared.
        .target(
            name: "ShinVideoTranscoder",
            dependencies: [
                .product(name: "ShinL10n", package: "ShinL10n"),
                .product(name: "ShinShared", package: "ShinShared")
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(name: "ShinFilesSSH", dependencies: [
            "ShinFiles",
            .product(name: "ShinSSH", package: "ShinSSH")
        ]),
        .testTarget(name: "ShinFilesTests", dependencies: [
            "ShinFiles", "ShinFilesSSH", "ShinVideoTranscoder", .product(name: "ShinL10n", package: "ShinL10n")
        ])
    ]
)
