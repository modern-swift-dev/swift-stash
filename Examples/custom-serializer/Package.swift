// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "CustomSerializerExample",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../..")
    ],
    targets: [
        .executableTarget(
            name: "CustomSerializerExample",
            dependencies: [
                .product(name: "SwiftStash", package: "swift-stash")
            ]
        )
    ]
)
