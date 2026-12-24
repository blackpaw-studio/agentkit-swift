// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "AgentKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AgentKit", targets: ["AgentKit"]),
        .library(name: "AgentActivityModel", targets: ["AgentActivityModel"]),
        .library(name: "AgentKitUI", targets: ["AgentKitUI"]),
        // Opt-in: an app that only chats depends on neither.
        .library(name: "AgentKitBuild", targets: ["AgentKitBuild"]),
        .library(name: "AgentKitGuestCapture", targets: ["AgentKitGuestCapture"]),
    ],
    dependencies: [
        // Parses fetched pages for read_page. Pinned exactly.
        .package(url: "https://github.com/scinfu/SwiftSoup.git", exact: "2.14.5"),
    ],
    targets: [
        .target(name: "AgentActivityModel", resources: [.process("Resources")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "AgentKit",
                dependencies: ["AgentActivityModel", .product(name: "SwiftSoup", package: "SwiftSoup")],
                resources: [.process("Resources")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        // The agent chat UI. Swift 6 language mode; AgentKit itself stays in v5 and never depends on this target.
        .target(name: "AgentKitUI", dependencies: ["AgentKit"], resources: [.process("Resources")],
                swiftSettings: [.swiftLanguageMode(.v6)]),
        // Builds, installs and runs apps on the device.
        .target(name: "AgentKitBuild", dependencies: ["AgentKit", "AgentActivityModel"],
                resources: [.process("Resources"), .copy("SDKIndex")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AgentKitBuildTests", dependencies: ["AgentKitBuild", "AgentKit", "AgentActivityModel"],
                    resources: [.copy("Fixtures")],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AgentKitTests", dependencies: ["AgentKit"],
                    resources: [.copy("Fixtures"), .process("Resources")],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AgentKitUITests", dependencies: ["AgentKitUI", "AgentKit"],
                    swiftSettings: [.swiftLanguageMode(.v6)]),
        // A minimal host: its own AgentChat, both slots, no NavigationStack. Compiles in Swift 6 so strict-concurrency
        // warnings from AgentKit or AgentKitUI surface here.
        .testTarget(name: "AgentKitUIHostTests", dependencies: ["AgentKitUI", "AgentKit"],
                    swiftSettings: [.swiftLanguageMode(.v6)]),
        // Guest-side crash capture, plain C so an app extension can link it and the macOS probe tests run it.
        // Named apart from the target of the same code in host apps: SwiftPM refuses two targets with one name.
        .target(name: "AgentKitGuestCapture"),
        // -O2 so the probe's frameless leaf is what a release guest looks like (no frame record to walk).
        .executableTarget(name: "AgentKitGuestCaptureProbe", dependencies: ["AgentKitGuestCapture"],
                          cSettings: [.unsafeFlags(["-O2"])]),
        .testTarget(name: "AgentKitGuestCaptureTests", dependencies: ["AgentKitGuestCapture", "AgentKitGuestCaptureProbe"],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
