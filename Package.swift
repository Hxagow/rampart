// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Rempart",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "RempartCore", path: "Sources/RempartCore"),
        .executableTarget(name: "Rampart", dependencies: ["RempartCore"], path: "Sources/RempartApp"),
        .executableTarget(name: "rempartd", dependencies: ["RempartCore"], path: "Sources/rempartd"),
        .testTarget(name: "RempartCoreTests", dependencies: ["RempartCore"], path: "Tests/RempartCoreTests"),
    ]
)
