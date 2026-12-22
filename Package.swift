// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "VoicemailArchiver",
    platforms: [.macOS("14.4")],
    targets: [
        // Looks for voicemail, read-only, and describes what it finds without any content.
        .target(name: "FinderCore", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "VoicemailFinder", dependencies: ["FinderCore"]),
        // Made-up home folders. No real data belongs in this repo.
        .target(name: "MadeUpData", linkerSettings: [.linkedLibrary("sqlite3")]),
        .executableTarget(name: "make-demo", dependencies: ["MadeUpData"]),
        .testTarget(name: "FinderCoreTests", dependencies: ["FinderCore", "MadeUpData"]),
    ]
)
