// swift-tools-version: 6.0
import PackageDescription

// No external dependencies: Foundation, Network and Observation ship with the system.
let package = Package(
    name: "AeroDeckCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "AeroDeckCore", targets: ["AeroDeckCore"]),
        .library(name: "AeroDeckFake", targets: ["AeroDeckFake"]),
        .executable(name: "aerodeck", targets: ["aerodeck"]),
    ],
    targets: [
        // Everything the app ships: MAVLink, the outbound whitelist, finder, telemetry, session.
        .target(name: "AeroDeckCore"),
        // The fake aircraft (listening sockets). Tests and the command-line tool only: the app does not link it.
        .target(name: "AeroDeckFake", dependencies: ["AeroDeckCore"]),
        .executableTarget(name: "aerodeck", dependencies: ["AeroDeckCore", "AeroDeckFake"]),
        .testTarget(
            name: "AeroDeckCoreTests",
            dependencies: ["AeroDeckCore", "AeroDeckFake"],
            resources: [.copy("Vectors")]
        ),
    ]
)
