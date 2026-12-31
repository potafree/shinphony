// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinHcFormat",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [.library(name: "ShinHcFormat", targets: ["ShinHcFormat"])],
    targets: [
        .target(name: "CHcMessage", exclude: ["CMakeLists.txt"], publicHeadersPath: "include"),
        .target(name: "ShinHcFormat", dependencies: ["CHcMessage"]),
        .testTarget(name: "ShinHcFormatTests", dependencies: ["ShinHcFormat", "CHcMessage"])
    ],
    cLanguageStandard: .c99
)
