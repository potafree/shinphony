// swift-tools-version: 5.9
import PackageDescription

// SP-01 skeleton: UIKit terminal view (SP-04): scrolling, system text input, selection, accessory keys.
// Placeholder only; the owning spike/stage task replaces this file.
let package = Package(
    name: "TerminalUI",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "TerminalUI", targets: ["TerminalUI"])
    ],
    dependencies: [.package(path: "../TerminalCore"), .package(path: "../TerminalRenderer"), .package(path: "../HostRender"),
                  .package(path: "../ShinModels"), .package(path: "../ShinDesign"), .package(path: "../ShinL10n"),
                  .package(path: "../ShinKit")],
    targets: [
        .target(name: "TerminalUI", dependencies: ["TerminalCore", "TerminalRenderer", "ShinModels", "ShinDesign", "ShinL10n",
                                                .product(name: "ShinKit", package: "ShinKit")]),
        .testTarget(name: "TerminalUITests", dependencies: ["TerminalUI", "TerminalCore", "TerminalRenderer", "ShinModels",
                                                            .product(name: "ShinKit", package: "ShinKit"),
                                                            .product(name: "ShinKitTesting", package: "ShinKit")],
                    exclude: ["Fixtures"]),
        .testTarget(name: "TerminalUIUIKitTests",
                    dependencies: ["TerminalUI", "TerminalCore", "TerminalRenderer", "HostRender", "ShinModels", "ShinDesign",
                                  .product(name: "ShinKit", package: "ShinKit"),
                                  .product(name: "ShinKitTesting", package: "ShinKit")])
    ]
)
