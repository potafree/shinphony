// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "HostRender",
    platforms: [.iOS(.v17), .macCatalyst(.v17), .macOS(.v14)],
    products: [
        .library(name: "HostRender", targets: ["HostRender"])
    ],
    targets: [
        .target(name: "HostRender", dependencies: []),
        .testTarget(name: "HostRenderUIKitTests", dependencies: ["HostRender"])
    ]
)
