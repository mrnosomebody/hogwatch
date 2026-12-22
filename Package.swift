// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Hogwatch",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "CSys", linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
        .target(name: "HogCore", dependencies: ["CSys"]),
        .executableTarget(name: "Hogwatch", dependencies: ["HogCore"]),
        .testTarget(name: "HogCoreTests", dependencies: ["HogCore", "CSys"]),
    ]
)
