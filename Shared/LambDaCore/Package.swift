// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "LambDaCore",
    platforms: [
        .macOS(.v14),
        .iOS(.v17)
    ],
    products: [
        .library(
            name: "LambDaCore",
            targets: ["LambDaCore"]
        )
    ],
    targets: [
        .target(
            name: "LambDaCore",
            path: "Sources/LambDaCore"
        ),
        .testTarget(
            name: "LambDaCoreTests",
            dependencies: ["LambDaCore"],
            path: "Tests/LambDaCoreTests"
        )
    ]
)
