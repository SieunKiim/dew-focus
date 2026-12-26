// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Dew",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "DewCore"),
        .executableTarget(name: "Dew", dependencies: ["DewCore"]),
        .executableTarget(name: "DewChecks", dependencies: ["DewCore"])
    ]
)
