// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Cmdamn",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "cmdamn", targets: ["CmdamnApp"]),
        .executable(name: "cmdamn-core-check", targets: ["CmdamnCoreChecks"]),
        .library(name: "CmdamnCore", targets: ["CmdamnCore"]),
    ],
    targets: [
        .target(name: "CmdamnCore"),
        .executableTarget(
            name: "CmdamnApp",
            dependencies: ["CmdamnCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
            ]
        ),
        .executableTarget(name: "CmdamnCoreChecks", dependencies: ["CmdamnCore"]),
    ]
)
