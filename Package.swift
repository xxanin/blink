// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "Blink",
    platforms: [.macOS(.v13)],
    targets: [
        // Pure logic (parsers, matching) — no AppKit, unit-tested.
        .target(name: "BlinkCore"),
        .executableTarget(
            name: "Blink",
            dependencies: ["BlinkCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "BlinkCoreTests", dependencies: ["BlinkCore"]),
    ]
)
