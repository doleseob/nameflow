// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "NameFlow",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "RenameCore", targets: ["RenameCore"]),
        .executable(name: "NameFlow", targets: ["NameFlow"]),
        .executable(name: "UpdateInstaller", targets: ["UpdateInstaller"])
    ],
    targets: [
        .target(name: "RenameCore"),
        .executableTarget(
            name: "NameFlow",
            dependencies: ["RenameCore"],
            resources: [.process("Resources")]
        ),
        .executableTarget(name: "UpdateInstaller"),
        .testTarget(name: "RenameCoreTests", dependencies: ["RenameCore"])
    ]
)
