// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Mach",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MachOCore", targets: ["MachOCore"]),
        .library(name: "MachOUI", targets: ["MachOUI"]),
        .executable(name: "Mach", targets: ["Mach"])
    ],
    targets: [
        // Immutable Mach-O models, formatting helpers and the sample `hello` fixture. No UI.
        .target(
            name: "MachOCore",
            path: "Sources/MachOCore"
        ),

        // Theme tokens, reducer + store, pure selectors and pure SwiftUI components.
        .target(
            name: "MachOUI",
            dependencies: ["MachOCore"],
            path: "Sources/MachOUI"
        ),

        // Thin app target: window scene, menu commands.
        .executableTarget(
            name: "Mach",
            dependencies: ["MachOCore", "MachOUI"],
            path: "Sources/Mach"
        ),

        // Swift Testing suites (`swift test`).
        .testTarget(
            name: "MachOCoreTests",
            dependencies: ["MachOCore"],
            path: "Tests/MachOCoreTests"
        ),
        .testTarget(
            name: "MachOUITests",
            dependencies: ["MachOCore", "MachOUI"],
            path: "Tests/MachOUITests"
        )
    ]
)
