// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AIBar",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "AIBar", targets: ["AIBar"]),
        .library(name: "AIBarCore", targets: ["AIBarCore"])
    ],
    targets: [
        .target(
            name: "AIBarCore",
            path: "Sources/AIBarCore"
        ),
        .executableTarget(
            name: "AIBar",
            dependencies: ["AIBarCore"],
            path: "Sources/AIBar"
        ),
        .testTarget(
            name: "AIBarTests",
            dependencies: ["AIBarCore"],
            path: "Tests/AIBarTests"
        )
    ]
)
