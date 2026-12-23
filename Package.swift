// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Loopsmith",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LoopsmithCore", swiftSettings: [.unsafeFlags(["-Ounchecked"], .when(configuration: .release))]),
        .executableTarget(name: "Loopsmith", dependencies: ["LoopsmithCore"]),
        .testTarget(name: "LoopsmithCoreTests", dependencies: ["LoopsmithCore"]),
    ]
)
