// swift-tools-version: 6.4

import PackageDescription

let package = Package(
    name: "SwiftStash",
    platforms: [
        .macOS(.v14),
        .iOS(.v17),
        .tvOS(.v17),
        .watchOS(.v10),
        .visionOS(.v1)
    ],
    products: [
        .library(name: "SwiftStash", targets: ["SwiftStash"]),
        .library(name: "SwiftStashNetworkTime", targets: ["SwiftStashNetworkTime"])
    ],
    dependencies: [
        .package(url: "https://github.com/MobileNativeFoundation/Kronos.git", .upToNextMajor(from: "4.3.1")),
        .package(url: "https://github.com/apple/swift-crypto.git", "3.0.0" ..< "6.0.0"),
        .package(url: "https://github.com/swiftlang/swift-docc-plugin", from: "1.5.0")
    ],
    targets: [
        .target(
            name: "SwiftStash",
            dependencies: [
                .product(
                    name: "Crypto",
                    package: "swift-crypto",
                    condition: .when(platforms: [.linux, .openbsd, .wasi])
                )
            ]
        ),
        .target(
            name: "SwiftStashNetworkTime",
            dependencies: [
                "SwiftStash",
                .product(
                    name: "Kronos",
                    package: "Kronos",
                    condition: .when(platforms: [.iOS, .macOS, .tvOS, .macCatalyst])
                )
            ]
        ),
        .testTarget(name: "SwiftStashTests", dependencies: ["SwiftStash"], path: "Tests/SwiftStash"),
        // Isolates code to the main actor by default, as Xcode's app template does.
        .testTarget(
            name: "SwiftStashMainActorTests",
            dependencies: ["SwiftStash"],
            path: "Tests/SwiftStashMainActor",
            swiftSettings: [.defaultIsolation(MainActor.self)]
        ),
        .testTarget(
            name: "SwiftStashNetworkTimeTests",
            dependencies: ["SwiftStashNetworkTime"],
            path: "Tests/SwiftStashNetworkTime"
        )
    ],
    swiftLanguageModes: [.v6]
)
