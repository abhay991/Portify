// swift-tools-version: 5.9

import PackageDescription

let package = Package(
    name: "Portify",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "Portify",
            path: "Portify",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .testTarget(
            name: "PortifyTests",
            dependencies: ["Portify"],
            path: "Tests/PortifyTests"
        )
    ]
)
