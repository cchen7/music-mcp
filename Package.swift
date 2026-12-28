// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "AgentDJ",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MCPCore", targets: ["MCPCore"]),
        .library(name: "Music", targets: ["Music"]),
        .library(name: "Transport", targets: ["Transport"])
    ],
    dependencies: [
        .package(url: "https://github.com/adam-fowler/swift-srp.git", exact: "2.4.1"),
        .package(url: "https://github.com/modelcontextprotocol/swift-sdk.git", exact: "0.12.1")
    ],
    targets: [
        .target(
            name: "MCPCore",
            dependencies: [
                .product(name: "MCP", package: "swift-sdk")
            ]
        ),
        .target(
            name: "Music",
            dependencies: [
                "MCPCore",
                .product(name: "SRP", package: "swift-srp")
            ]
        ),
        .target(
            name: "Transport",
            dependencies: [
                "MCPCore",
                "Music",
                .product(name: "MCP", package: "swift-sdk")
            ]
        ),
        .testTarget(
            name: "AgentDJCoreTests",
            dependencies: [
                "MCPCore",
                "Music",
                "Transport",
                .product(name: "MCP", package: "swift-sdk")
            ],
            path: "Tests/AgentDJCoreTests"
        )
    ]
)
