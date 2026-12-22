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
        .target(
            name: "CSQLCipher",
            exclude: ["LICENSE.md"],
            cSettings: [
                .define("SQLITE_HAS_CODEC"),
                .define("SQLITE_TEMP_STORE", to: "2"),
                .define("SQLITE_THREADSAFE", to: "1"),
                .define("SQLITE_ENABLE_FTS5"),
                .define("SQLITE_OMIT_LOAD_EXTENSION"),
                .define("SQLITE_EXTRA_INIT", to: "sqlcipher_extra_init"),
                .define("SQLITE_EXTRA_SHUTDOWN", to: "sqlcipher_extra_shutdown"),
                .define("HAVE_USLEEP", to: "1"),
                .define("HAVE_STDINT_H", to: "1"),
                .define("NDEBUG"),
                .define("SQLCIPHER_CRYPTO_CC"),
            ],
            linkerSettings: [.linkedFramework("Security"), .linkedFramework("Foundation")]
        ),
        // The archive: import, encryption, queries, export, backup, restore.
        .target(name: "VoicemailCore", dependencies: ["CSQLCipher"]),
        .executableTarget(name: "VoicemailArchiverApp", dependencies: ["VoicemailCore"]),
        // Made-up voicemails for the archive.
        .target(name: "MadeUpVoicemail", dependencies: ["VoicemailCore"]),
        .executableTarget(name: "make-voicemail", dependencies: ["MadeUpVoicemail"]),
        .testTarget(name: "VoicemailCoreTests", dependencies: ["VoicemailCore", "MadeUpVoicemail"]),
        .testTarget(name: "FinderCoreTests", dependencies: ["FinderCore", "MadeUpData"]),
    ]
)
