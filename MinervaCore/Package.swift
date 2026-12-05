// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "MinervaCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [
        .library(name: "MinervaCore", targets: ["MinervaCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/scinfu/SwiftSoup.git", exact: "2.14.5"),
    ],
    targets: [
        .target(name: "MinervaCore", dependencies: ["SwiftSoup"]),
        .testTarget(
            name: "MinervaCoreTests",
            dependencies: ["MinervaCore"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
