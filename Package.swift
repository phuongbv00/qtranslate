// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "qTranslate",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic (providers, SSE parsing, prompts) — unit-testable, no AppKit.
        .target(name: "qTranslateCore", path: "Sources/qTranslateCore"),
        // The menu bar app.
        .executableTarget(
            name: "qTranslate",
            dependencies: ["qTranslateCore"],
            path: "Sources/qTranslate",
            linkerSettings: [
                // SwiftPM stamps the binary with sdk == deployment target (14.0), which makes
                // macOS run the app in compatibility mode: no Liquid Glass for system controls.
                // Record the real SDK version instead (QTRANSLATE_SDK, set by build-app.sh).
                .unsafeFlags([
                    "-Xlinker", "-platform_version", "-Xlinker", "macos",
                    "-Xlinker", "14.0", "-Xlinker", Context.environment["QTRANSLATE_SDK"] ?? "26.0",
                ]),
            ]
        ),
        .testTarget(
            name: "qTranslateTests",
            dependencies: ["qTranslateCore"],
            path: "Tests/qTranslateTests"
        ),
    ]
)
