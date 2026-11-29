// swift-tools-version:5.9
// DuoCore — pure-Swift logic: link classification, metadata extraction, prices, short titles, classification,
// collection themes, backup container, wishlist text export. Runs on Linux, so it is tested cheaply in CI: swift test
//
// One dependency: SwiftSoup (MIT, pure Swift, iOS + Linux) for HTML parsing — microdata, RDFa and HTML fallbacks need
// a real DOM; regular expressions are too fragile for that.
import PackageDescription

let package = Package(
    name: "DuoCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "DuoCore", targets: ["DuoCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/scinfu/SwiftSoup.git", exact: "2.14.5"),
    ],
    targets: [
        .target(name: "DuoCore", dependencies: ["SwiftSoup"], path: "Sources/DuoCore"),
        // Measures extraction quality on real public links (CI only): swift run duo-probe <urls.txt>
        .executableTarget(name: "duo-probe", dependencies: ["DuoCore"], path: "Sources/duo-probe"),
        .testTarget(name: "DuoCoreTests", dependencies: ["DuoCore"], path: "Tests/DuoCoreTests",
                    resources: [.copy("Fixtures")]),
    ]
)
