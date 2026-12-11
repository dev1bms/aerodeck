// swift-tools-version: 6.0
import PackageDescription

// No external dependencies: Foundation, Network and Observation ship with the system.
let package = Package(
    name: "Q450Core",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "Q450Core", targets: ["Q450Core"]),
        .library(name: "Q450Fake", targets: ["Q450Fake"]),
        .executable(name: "q450-tool", targets: ["q450-tool"]),
    ],
    targets: [
        // Everything the app ships: MAVLink, the outbound whitelist, finder, telemetry, session.
        .target(name: "Q450Core"),
        // The fake aircraft (listening sockets). Tests and the command-line tool only: the app does not link it.
        .target(name: "Q450Fake", dependencies: ["Q450Core"]),
        .executableTarget(name: "q450-tool", dependencies: ["Q450Core", "Q450Fake"]),
        .testTarget(
            name: "Q450CoreTests",
            dependencies: ["Q450Core", "Q450Fake"],
            resources: [.copy("Vectors")]
        ),
    ]
)
