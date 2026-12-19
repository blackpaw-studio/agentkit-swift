// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "AgentKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "AgentKit", targets: ["AgentKit"]),
        .library(name: "AgentActivityModel", targets: ["AgentActivityModel"]),
    ],
    dependencies: [
        // Parses fetched pages for read_page. Pinned exactly.
        .package(url: "https://github.com/scinfu/SwiftSoup.git", exact: "2.14.5"),
    ],
    targets: [
        .target(name: "AgentActivityModel", swiftSettings: [.swiftLanguageMode(.v5)]),
        .target(name: "AgentKit",
                dependencies: ["AgentActivityModel", .product(name: "SwiftSoup", package: "SwiftSoup")],
                swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AgentKitTests", dependencies: ["AgentKit"],
                    resources: [.copy("Fixtures")],
                    swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
