// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "SELPHYCP1500Print",
    // One build for two apps (scripts/make-app.sh): the normal one, which asks for macOS 27 in its
    // Info.plist, and the one for macOS 14 to 26 (Apple silicon). The tests run on macOS 27 only
    // (GitHub has no macOS 14 machines); the second app is also opened on macOS 15 and 26 (job "older-macos").
    platforms: [.macOS("14.0")],
    products: [
        .executable(name: "SELPHYCP1500Print", targets: ["SELPHYCP1500Print"]),
        // The macOS Share menu entry, packed into the app by scripts/make-app.sh.
        .executable(name: "SELPHYShareExtension", targets: ["SELPHYShareExtension"])
    ],
    targets: [
        // Vendored LittleCMS (see Sources/CLittleCMS/VENDORED.md): identical numerical
        // behaviour on Linux and macOS, no Homebrew dependency.
        .target(
            name: "CLittleCMS",
            path: "Sources/CLittleCMS",
            exclude: ["LICENSE", "VENDORED.md"],
            sources: ["src"],
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("src"),
                .define("HasTHREADS", to: "1"),
                .define("HAVE_GMTIME_R", to: "1")
            ]
        ),
        // Portable colour core (also built and tested on Linux through CMakeLists.txt).
        .target(
            name: "SELPHYColorCore",
            dependencies: ["CLittleCMS"],
            path: "Sources/SELPHYColorCore",
            publicHeadersPath: "include"
        ),
        // The printer queue (CUPS, macOS only): its state, the user's jobs, a JPEG sent as it is.
        .target(
            name: "CPrintQueue",
            path: "Sources/CPrintQueue",
            publicHeadersPath: "include",
            linkerSettings: [.linkedLibrary("cups")]
        ),
        // Which files are photos the app reads and how a lent photo is copied: shared by the app
        // and its Share extension.
        .target(
            name: "PhotoImport",
            path: "Sources/PhotoImport"
        ),
        // The REST APIs of PhotoPrism (1.3) and Immich, read only: Foundation only, also built and tested on Linux
        // (scripts/test-photo-servers-linux.sh, against a real PhotoPrism and a real Immich in the CI).
        .target(
            name: "PhotoServerClient",
            path: "Sources/PhotoServerClient"
        ),
        .executableTarget(
            name: "SELPHYCP1500Print",
            dependencies: ["SELPHYColorCore", "CPrintQueue", "PhotoImport", "PhotoServerClient"],
            path: "Sources/SELPHYCP1500Print"
        ),
        // The Share extension (an .appex inside the app). Its process starts in NSExtensionMain,
        // as with Xcode's app extension targets.
        .executableTarget(
            name: "SELPHYShareExtension",
            dependencies: ["PhotoImport"],
            path: "Sources/SELPHYShareExtension",
            linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]
        ),
        .testTarget(
            name: "SELPHYCP1500PrintTests",
            dependencies: ["SELPHYCP1500Print", "SELPHYColorCore", "PhotoImport", "PhotoServerClient"],
            path: "Tests/SELPHYCP1500PrintTests"
        ),
        .testTarget(
            name: "PhotoServerClientTests",
            dependencies: ["PhotoServerClient"],
            path: "Tests/PhotoServerClientTests"
        )
    ],
    // Swift 6 language mode: complete, compile-time data-race checking.
    swiftLanguageModes: [.v6]
)
