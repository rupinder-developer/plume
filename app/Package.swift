// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Plume",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Plume",
            path: "Sources/Plume",
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .testTarget(
            name: "PlumeTests",
            dependencies: ["Plume"],
            path: "Tests/PlumeTests"
        ),
    ]
)
