// swift-tools-version: 6.0
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "SwiftHubDownload",
    defaultLocalization: "zh",
    platforms: [
        .iOS(.v17),
        .macOS(.v15),
    ],
    products: [
        // Products define the executables and libraries a package produces, making them visible to other packages.
        .library(
            name: "SwiftHubDownload",
            targets: ["SwiftHubDownload"]
        ),
        .executable(
            name: "SwiftHubDownloadCLI",
            targets: ["SwiftHubDownloadCLI"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/huggingface/swift-transformers.git", from: "1.2.0"),
    ],
    targets: [
        .target(
            name: "SwiftHubDownload",
            dependencies: [
                .product(name: "Hub", package: "swift-transformers"),
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .executableTarget(
            name: "SwiftHubDownloadCLI",
            dependencies: [
                "SwiftHubDownload"
            ],
            swiftSettings: [
                .swiftLanguageMode(.v6),
            ]
        ),
        .testTarget(
            name: "SwiftHubDownloadTests",
            dependencies: ["SwiftHubDownload"]
        )
    ]
)
