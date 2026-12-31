// swift-tools-version: 5.9
import PackageDescription

// RemoteTerminalSource protocol and sources: SP-09 replay/echo, SP-07 PTY +
// herdr core (hc), SP-08 Rex. No libssh2 here: the app wires sources to SSH
// channels in App/Wiring (ByteChannelTransport).
let package = Package(
    name: "Sessions",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "Sessions", targets: ["Sessions"])
    ],
    // No TerminalCore dependency: no Sessions source imports it (sources
    // deliver bytes via callbacks; the caller wires them to TerminalCore).
    dependencies: [
        .package(path: "../ShinL10n"),
        .package(path: "../ShinModels"),
        .package(path: "../ShinMosh"),
    ],
    targets: [
        .target(name: "Sessions", dependencies: ["ShinL10n", "ShinModels", "ShinMosh"]),
        .testTarget(name: "SessionsTests", dependencies: ["Sessions", "ShinL10n", "ShinModels", "ShinMosh"]),
    ]
)
