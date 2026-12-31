// swift-tools-version: 5.9
// Remote screen core (iter-20261130-remote-screen): the screen host and its
// client (engine C) over an app-supplied byte stream, framebuffer as
// CVPixelBuffer. Flutter-free so `swift test` runs on the host; the Flutter
// plugin glue lives in RemoteScreenPlugin.swift.
import PackageDescription

let package = Package(
  name: "ShinphonyRemoteScreen",
  platforms: [.iOS(.v15), .macOS(.v12)],
  products: [.library(name: "ShinphonyRemoteScreen", targets: ["ShinphonyRemoteScreen"])],
  targets: [
    .target(name: "ShinphonyRemoteScreen"),
    .testTarget(name: "ShinphonyRemoteScreenTests", dependencies: ["ShinphonyRemoteScreen"],
                // PR-H2 golden vectors (potafree/shinphony hook/native/screen-host-core/test_vectors).
                resources: [.copy("Fixtures/udp_media_v1.json")])
  ]
)
