// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ShinMarkdown",
    platforms: [.iOS(.v17), .macOS(.v14), .macCatalyst(.v17)],
    products: [
        .library(name: "ShinMarkdown", targets: ["ShinMarkdown"])
    ],
    targets: [
        .target(name: "CMarkdown", exclude: ["LICENSE.md", "README.md"], publicHeadersPath: "include"),
        .target(name: "CMermaid", publicHeadersPath: "include"),
        .target(name: "ShinMarkdown", dependencies: ["CMarkdown", "CMermaid"]),
        .testTarget(name: "ShinMarkdownTests", dependencies: ["ShinMarkdown"])
    ],
    cLanguageStandard: .c99
)
