// swift-tools-version: 5.9
import PackageDescription

// SP-01 skeleton: Benchmark scenarios and shinphony.term-bench.v1 output (SP-09).
// Placeholder only; the owning spike/stage task replaces this file.
let package = Package(
    name: "Bench",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "Bench", targets: ["Bench"])
    ],
    dependencies: [.package(path: "../Sessions"), .package(path: "../TerminalCore")],
    targets: [
        .target(name: "Bench", dependencies: ["Sessions", "TerminalCore"]),
        .testTarget(name: "BenchTests", dependencies: ["Bench"])
    ]
)
