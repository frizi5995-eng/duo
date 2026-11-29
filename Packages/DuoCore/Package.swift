// swift-tools-version:5.9
// DuoCore — pure-Swift logic (Foundation only): link classification, metadata parsing, backup container,
// wishlist text export, AI request building. Runs on Linux, so it is tested cheaply in CI:  swift test
import PackageDescription

let package = Package(
    name: "DuoCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DuoCore", targets: ["DuoCore"]),
    ],
    targets: [
        .target(name: "DuoCore", path: "Sources/DuoCore"),
        .testTarget(name: "DuoCoreTests", dependencies: ["DuoCore"], path: "Tests/DuoCoreTests"),
    ]
)
