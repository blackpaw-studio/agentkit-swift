// swift-tools-version: 6.4
import PackageDescription

// An app that only chats: it depends on AgentKit and AgentKitUI and nothing else. scripts/check-chat-only.sh builds
// it and fails if a build target came along.
let package = Package(
    name: "ChatOnly",
    platforms: [.iOS(.v17), .macOS(.v14)],
    // Named, so the sample resolves whatever the checkout's folder is called.
    dependencies: [.package(name: "AgentKit", path: "../..")],
    targets: [
        .target(name: "ChatOnly", dependencies: [
            .product(name: "AgentKit", package: "AgentKit"),
            .product(name: "AgentKitUI", package: "AgentKit"),
        ]),
    ]
)
