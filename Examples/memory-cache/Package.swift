// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "MemoryCacheExample",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "swift-stash", path: "../..")
    ],
    targets: [
        .executableTarget(
            name: "MemoryCacheExample",
            dependencies: [
                .product(name: "SwiftStash", package: "swift-stash")
            ]
        )
    ]
)
