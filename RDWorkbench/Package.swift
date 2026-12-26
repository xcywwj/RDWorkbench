// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "RDWorkbench",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "App",
            path: "Sources/App",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)
