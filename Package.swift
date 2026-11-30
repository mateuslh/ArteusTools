// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "ArteusTools",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "ArteusTools",
            path: "Sources/ArteusTools"
        ),
        .testTarget(
            name: "ArteusToolsTests",
            dependencies: ["ArteusTools"]
        )
    ]
)
