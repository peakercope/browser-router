// swift-tools-version: 6.0
// Browser Router: opens each link in a browser chosen by the app that sent it.
import PackageDescription

let package = Package(
    name: "BrowserRouter",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "BrowserRouter", targets: ["BrowserRouter"]),
    ],
    targets: [
        // Pure models, routing engine and configuration. Foundation only (no AppKit, no Darwin process APIs).
        .target(name: "RouterCore", path: "Sources/RouterCore"),
        // Apple Event sender → source application resolution (Darwin + AppKit).
        .target(name: "ApplicationDetector", dependencies: ["RouterCore"], path: "Sources/ApplicationDetector"),
        // Browser discovery, availability and explicit launch (AppKit).
        .target(name: "BrowserSupport", dependencies: ["RouterCore"], path: "Sources/BrowserSupport"),
        // Coordinator (validate → resolve → decide → launch → report), behind protocols so it is testable.
        .target(
            name: "URLRouting",
            dependencies: ["RouterCore", "ApplicationDetector", "BrowserSupport"],
            path: "Sources/URLRouting"
        ),
        // Settings view models: testable with fakes, no SwiftUI views.
        .target(
            name: "SettingsSupport",
            dependencies: ["RouterCore", "BrowserSupport"],
            path: "Sources/SettingsSupport"
        ),
        // The menu-bar application: wiring and AppKit/SwiftUI surfaces only.
        .executableTarget(
            name: "BrowserRouter",
            dependencies: ["RouterCore", "ApplicationDetector", "BrowserSupport", "URLRouting", "SettingsSupport"],
            path: "Sources/BrowserRouter"
        ),

        // Test-only executables, assembled into build/fixtures by scripts/build.sh. Never shipped.
        .executableTarget(name: "SenderFixture", path: "Sources/Fixtures/SenderFixture"),
        .executableTarget(name: "RecorderBrowser", path: "Sources/Fixtures/RecorderBrowser"),

        .testTarget(name: "RoutingEngineTests", dependencies: ["RouterCore"], path: "Tests/RoutingEngineTests"),
        .testTarget(name: "ConfigurationTests", dependencies: ["RouterCore"], path: "Tests/ConfigurationTests"),
        .testTarget(
            name: "ApplicationDetectorTests",
            dependencies: ["ApplicationDetector", "RouterCore"],
            path: "Tests/ApplicationDetectorTests"
        ),
        .testTarget(
            name: "BrowserRegistryTests",
            dependencies: ["BrowserSupport", "RouterCore"],
            path: "Tests/BrowserRegistryTests"
        ),
        .testTarget(
            name: "URLHandlerTests",
            dependencies: ["URLRouting", "RouterCore", "ApplicationDetector", "BrowserSupport"],
            path: "Tests/URLHandlerTests"
        ),
        .testTarget(
            name: "SettingsTests",
            dependencies: ["SettingsSupport", "RouterCore", "BrowserSupport"],
            path: "Tests/SettingsTests"
        ),
    ]
)
