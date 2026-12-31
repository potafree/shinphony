// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinDesign",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinDesign", targets: ["ShinDesign"])
    ],
    dependencies: [.package(path: "../HostRender"), .package(path: "../ShinL10n")],
    targets: [
        .target(name: "ShinDesign", dependencies: ["ShinL10n"]),
        .testTarget(
            name: "ShinDesignTests",
            dependencies: ["ShinDesign"],
            exclude: ["Tokens/Fixtures/generate_moshi_fixture.py"],
            resources: [.process("Tokens/Fixtures/moshi_fixture.json")]
        ),
        .testTarget(name: "ShinDesignUIKitTests", dependencies: ["ShinDesign", "HostRender", "ShinL10n"])
    ]
)
