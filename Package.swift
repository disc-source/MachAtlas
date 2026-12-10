// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MachAtlas",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MachOCore", targets: ["MachOCore"]),
        .library(name: "MachOUI", targets: ["MachOUI"]),
        .library(name: "MachOBridge", targets: ["MachOBridge"]),
        .executable(name: "MachAtlas", targets: ["MachAtlas"])
    ],
    dependencies: [
        // The byte-level parser. Tracks main: the 1.0.0 tag predates the API the bridge uses.
        .package(url: "https://github.com/disc-source/MachOParser.git", branch: "main")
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

        // Maps MachOParser's 1:1 C structures onto the explorer's view models. The only target that
        // sees the parser; MachOCore and MachOUI stay independent of it.
        .target(
            name: "MachOBridge",
            dependencies: ["MachOCore", .product(name: "MachOParser", package: "MachOParser")],
            path: "Sources/MachOBridge"
        ),

        // Thin app target: window scene, menu commands.
        .executableTarget(
            name: "MachAtlas",
            dependencies: ["MachOCore", "MachOUI", "MachOBridge"],
            path: "Sources/MachAtlas"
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
        ),
        .testTarget(
            name: "MachOBridgeTests",
            dependencies: ["MachOCore", "MachOUI", "MachOBridge"],
            path: "Tests/MachOBridgeTests"
        )
    ]
)
