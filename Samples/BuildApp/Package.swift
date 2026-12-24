// swift-tools-version: 6.4
import PackageDescription

// An app that builds apps: it depends on AgentKit, AgentKitBuild and AgentKitGuestCapture. CI builds it. The code in
// AgentKitBuild's getting-started article is copied from its sources.
let package = Package(
    name: "BuildApp",
    platforms: [.iOS(.v17), .macOS(.v14)],
    // Named, so the sample resolves whatever the checkout's folder is called.
    dependencies: [.package(name: "AgentKit", path: "../..")],
    targets: [
        .target(name: "BuildApp", dependencies: [
            .product(name: "AgentKit", package: "AgentKit"),
            .product(name: "AgentKitBuild", package: "AgentKit"),
            // A shipping app links this into the extension that runs built apps, not into the app itself.
            .product(name: "AgentKitGuestCapture", package: "AgentKit"),
        ]),
    ]
)
