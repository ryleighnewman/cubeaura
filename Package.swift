// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Aura",
    platforms: [.macOS(.v14)],
    targets: [
        // All app logic + views live here so they are importable and testable.
        .target(
            name: "AuraKit",
            path: "Sources/AuraKit"
        ),
        // Thin GUI executable: just the @main App entry point.
        .executableTarget(
            name: "Aura",
            dependencies: ["AuraKit"],
            path: "Sources/Aura"
        ),
        // Headless diagnostic: reads + parses live device data via AuraKit.
        .executableTarget(
            name: "AuraProbe",
            dependencies: ["AuraKit"],
            path: "Sources/AuraProbe"
        ),
        .testTarget(
            name: "AuraTests",
            dependencies: ["AuraKit"],
            path: "Tests/AuraTests"
        )
    ]
)
