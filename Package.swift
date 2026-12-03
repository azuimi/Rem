// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "Rem",
    platforms: [.macOS(.v13)],
    targets: [
        // Pure logic (no AppKit): text cleaning, dictionary, HTTP/SSE parsing, pricing, prompts.
        .target(name: "RemCore", path: "Sources/RemCore"),
        // The menu-bar app.
        .executableTarget(
            name: "Rem",
            dependencies: ["RemCore"],
            path: "Sources/Rem",
            linkerSettings: [.linkedFramework("Carbon")]
        ),
        .testTarget(name: "RemCoreTests", dependencies: ["RemCore"], path: "Tests/RemCoreTests"),
    ]
)
