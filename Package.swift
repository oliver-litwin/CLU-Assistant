// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CLU",
    platforms: [.macOS(.v26)],
    targets: [
        .executableTarget(
            name: "CLU",
            path: "Sources",
            exclude: ["Assets"],   // icon + logo are bundled by the build script
            swiftSettings: [
                .swiftLanguageMode(.v6)   // keep Swift 5 mode to avoid strict-concurrency errors
            ],
            linkerSettings: [
                .linkedFramework("Speech"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("Vision"),
                .linkedFramework("UserNotifications"),
                .linkedFramework("WebKit")
                // PDFKit / UniformTypeIdentifiers are autolinked via `import`.
            ]
        ),
        // Logic tests — `swift test`. Not built by `swift build` / the build script.
        .testTarget(
            name: "CLUTests",
            dependencies: ["CLU"],
            path: "Tests/CLUTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        )
    ]
)
