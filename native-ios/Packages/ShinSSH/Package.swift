// swift-tools-version: 5.9
import PackageDescription

// SP-05: async Swift wrapper over libssh2 1.11.1 (BSD-3-Clause) with
// OpenSSL 3.5.10 libcrypto (Apache-2.0), merged into one static XCFramework
// under Vendor/ by tool/build_vendor.py from SHA-256-pinned release tarballs;
// Vendor/binary-sha256.json pins the outputs (see Vendor/README.md).
let package = Package(
    name: "ShinSSH",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "ShinSSH", targets: ["ShinSSH"])
    ],
    targets: [
        .binaryTarget(name: "CLibssh2", path: "Vendor/CLibssh2.xcframework"),
        .target(name: "ShinSSH", dependencies: ["CLibssh2"]),
        .testTarget(name: "ShinSSHTests", dependencies: ["ShinSSH"])
    ]
)
