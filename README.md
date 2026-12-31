# SwiftStash

SwiftStash is a cache for values that are slow to fetch or compute. `Cache` is an actor, so tasks can share it. You choose how long values stay fresh, which entries leave a full cache first (FIFO, LIFO, or LRU), and whether entries stay in memory or are also written to disk, encrypted if you want.

**[Read the documentation](https://modern-swift-dev.github.io/docs/swift-stash/)** for the guides and the API reference.

## Install

Add the package:

```swift title="Package.swift"
dependencies: [
    .package(
        url: "https://github.com/modern-swift-dev/swift-stash.git",
        from: "3.0.0"
    )
]
```

Add the `SwiftStash` library to your target:

```swift title="Package.swift"
.target(
    name: "MyTarget",
    dependencies: [
        .product(name: "SwiftStash", package: "swift-stash")
    ]
)
```

SwiftStash needs Swift 6.4. It supports Linux, and macOS 14, iOS 17, tvOS 17, watchOS 10, visionOS 1, or newer. To [expire entries with network time](https://modern-swift-dev.github.io/docs/swift-stash/documentation/network-time/), also add the `SwiftStashNetworkTime` library.

## Use

```swift
import SwiftStash

let cache = Cache(
    policy: .lru(threshold: 5 * 60),
    storageEngine: MemoryStorageEngine<String, String>()
)

await cache.add("Ada", for: "current-user")
let name = await cache["current-user"]
```

The [examples](Examples/README.md) are complete programs for memory, disk, and encrypted caches, and for a custom serializer.

## Contribute

See [CONTRIBUTING.md](CONTRIBUTING.md). SwiftStash is available under the [MIT license](LICENSE).
