// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TerminalRenderer",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TerminalRenderer", targets: ["TerminalRenderer"])
    ],
    dependencies: [
        .package(path: "../TerminalCore"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinDesign"),
    ],
    targets: [
        .target(
            name: "TerminalRenderer",
            dependencies: ["TerminalCore", "ShinModels", "ShinDesign"],
            resources: [.process("Fonts/Resources")]
        ),
        .testTarget(
            name: "TerminalRendererTests",
            dependencies: ["TerminalRenderer", "TerminalCore", "ShinModels", "ShinDesign"]
        )
    ]
)
