// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StandupNotes",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "StandupNotes",
            path: "Sources/StandupNotes",
            linkerSettings: [
                .linkedFramework("Carbon") // global hotkey registration
            ]
        )
    ],
    swiftLanguageModes: [.v5]
)
