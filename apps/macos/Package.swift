// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ThumbnailGridStudio",
    defaultLocalization: "en",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(
            name: "ThumbnailGridStudio",
            targets: ["ThumbnailGridStudio"]
        ),
        .executable(
            name: "thumbnail-grid-studio-cli",
            targets: ["ThumbnailGridStudioCLI"]
        )
    ],
    targets: [
        .target(
            name: "ThumbnailGridStudioLocalization",
            resources: [.process("Resources")]
        ),
        .executableTarget(
            name: "ThumbnailGridStudio",
            dependencies: ["ThumbnailGridStudioLocalization"],
            path: "Sources/ThumbnailGridStudio",
            resources: [
                .process("Resources")
            ]
        ),
        .executableTarget(
            name: "ThumbnailGridStudioCLI",
            dependencies: ["ThumbnailGridStudioLocalization"],
            path: "Sources/ThumbnailGridStudioCLI"
        ),
        .testTarget(
            name: "ThumbnailGridStudioTests",
            dependencies: ["ThumbnailGridStudio", "ThumbnailGridStudioLocalization"],
            path: "Tests/ThumbnailGridStudioTests"
        )
    ]
)
