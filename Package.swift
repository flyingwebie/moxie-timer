// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "MoxieTimer",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "MoxieTimer",
            path: "Sources/MoxieTimer", resources: [.copy("Resources")]
        ),
        .testTarget(
            name: "MoxieTimerTests",
            dependencies: ["MoxieTimer"],
            path: "Tests/MoxieTimerTests"
        )
    ]
)
