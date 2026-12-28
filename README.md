# SwiftStash

SwiftStash is a small, concurrency-safe cache for Swift. It provides an actor-isolated API, configurable FIFO, LIFO, and LRU eviction, and interchangeable memory or disk storage engines.

[Read the guide](https://modern-swift-dev.github.io/docs/swift-stash/) or open the [SwiftStash API reference](https://modern-swift-dev.github.io/docs/swift-stash/api/documentation/swiftstash/).

## Requirements

- Swift 6.4+
- macOS 14+
- iOS and tvOS 17+
- watchOS 10+
- visionOS 1+
- Linux with Swift 6.4+

## Installation

Add SwiftStash to your package dependencies:

```swift
dependencies: [
    .package(
        url: "https://github.com/modern-swift-dev/swift-stash.git",
        from: "2.1.0"
    )
]
```

Then add the `SwiftStash` library to the dependencies of your target:

```swift
.target(
    name: "MyTarget",
    dependencies: [
        .product(name: "SwiftStash", package: "swift-stash")
    ]
)
```

To use network time for expiration, also add the `SwiftStashNetworkTime` library, which uses [Kronos](https://github.com/MobileNativeFoundation/Kronos):

```swift
.product(name: "SwiftStashNetworkTime", package: "swift-stash")
```

## Quick start

```swift
import SwiftStash

let storage = MemoryStorageEngine<String, String>()
let cache = Cache(
    policy: .lru(threshold: 5 * 60),
    storageEngine: storage
)

await cache.add("Ada", for: "current-user")

if let name = await cache["current-user"] {
    print(name)
}

await cache.evictUntil(maxCount: 100)
```

`Cache` is an actor, so calls from outside its isolation domain use `await`. Values stored in a cache must be `Sendable`. Each cache runs on its own serial dispatch queue, so blocking disk I/O doesn't hold up the threads Swift concurrency uses for other tasks. Creating a cache doesn't touch storage; it loads its entries when first used.

Each cache has one key type. Use a string-backed enum when the set of keys is known:

```swift
enum ProfileKey: String, CacheKey {
    case current
    case selected
}

let storage = MemoryStorageEngine<ProfileKey, Profile>()
let cache = Cache(storageEngine: storage)

await cache.add(profile, for: .current)
let currentProfile = await cache[.current]
```

`String` also conforms to `CacheKey`. A custom key can conform by providing a lossless `stringValue` representation and `init?(stringValue:)`.

To fetch a value only when the cache doesn't hold it, use `value(for:expiresAfter:orFetch:)`. Concurrent calls for the same key share one fetch, and a fetch that throws caches nothing:

```swift
let profile = try await cache.value(for: .current, expiresAfter: 600) {
    try await api.currentProfile()
}
```

## Storage engines

`MemoryStorageEngine` gives the cache no persistent backing. Values remain in the `Cache` actor until they are removed or the cache is released.

`DiskStorageEngine` stores each entry in the app's caches directory, in a folder named after the bundle identifier. Processes without a bundle identifier, such as command-line tools, use their process name instead. SwiftStash includes serializers for `Codable` values (`JsonDiskStorageSerializer`) and strings (`TextDiskStorageSerializer`):

```swift
let storage = DiskStorageEngine(
    directory: "profiles",
    keyType: ProfileKey.self,
    serializer: JsonDiskStorageSerializer<Profile>()
)
let cache = Cache(storageEngine: storage)
```

The engine creates the named subdirectory when it is initialized, and recreates it if it's removed. To store entries elsewhere, such as in Application Support, which the system doesn't purge, pass a directory URL instead:

```swift
let storage = DiskStorageEngine(
    directory: URL.applicationSupportDirectory.appendingPathComponent("profiles"),
    keyType: ProfileKey.self,
    serializer: JsonDiskStorageSerializer<Profile>()
)
```

Unlike the caches directory, Application Support is included in device backups. To keep a cache out of them, set `isExcludedFromBackup` on its directory after creating the engine:

```swift
var directory = URL.applicationSupportDirectory.appendingPathComponent("profiles")
var resourceValues = URLResourceValues()
resourceValues.isExcludedFromBackup = true
try directory.setResourceValues(resourceValues)
```

Set it again whenever the directory has been recreated, such as at each launch, since a new directory doesn't keep the setting.

Use one live cache per directory, and share that cache where you need its entries. A cache doesn't notice changes another cache makes to its directory, so two caches using one directory can lose each other's new entries, return outdated values, or bring back removed entries. Creating an engine for a directory that a live engine with another key type, value type, serializer type, or encryption key uses stops the process. The engine doesn't detect the other cases, including serializers of the same type with different settings, such as two text encodings, which delete or misread each other's entries.

A cache lists its directory once, when it's first used. If the directory can't be listed, the cache starts without the stored entries, and doesn't see them until you create a new cache. The engine logs that failure, and failures to delete entry files, without revealing cache keys or values.

Disk writes report failure by returning `false` from the storage engine; cache mutation APIs do not throw when persistence fails. The cache then keeps the value in memory only, and deletes the value it replaces from storage.

Each entry file holds a small metadata header followed by the serialized value as is. Files written by earlier releases remain readable and are rewritten in the current format when loaded, but earlier releases can't read the current format.

A cache backed by `DiskStorageEngine` reads only each entry's metadata when it's first used, and reads a value from disk the first time it's needed. Loaded values stay in memory for fast reads; call `unloadValues()` to release them. On Apple platforms, the cache also releases them whenever the system reports memory pressure. The entries stay on disk and are read again on demand.

You can support another persistence mechanism by conforming a type to `StorageEngine`, or support another disk representation by conforming to `DiskStorageSerializer`.

## Eviction

Choose a policy when creating a cache:

- `fifo(threshold:)` removes the oldest entries first.
- `lifo(threshold:)` removes the newest entries first when reducing by count.
- `lru(threshold:)` removes the least recently accessed entries first.

The threshold is measured in seconds; pass `.infinity` for entries that never expire by age, such as in a cache bounded only by `maxCount` or a cost limit. An entry can also have its own lifetime; it then expires at the end of that lifetime or at the policy's threshold, whichever comes first:

```swift
await cache.add(token, for: "session", expiresAfter: 60)
```

Reads never return an expired entry: reading one removes it and returns `nil`. With `lru`, reads are also persisted so access times survive a reload: an entry's access is written at most once every 1% of the threshold, and at most once a minute, so an entry reloaded from storage expires at most 1% of the threshold early. The other policies don't write on reads. Use `contains(_:)` to check for an entry, or `values()` to list them, without counting as an access. Call `evictExpired()` to remove all expired entries, or `evictUntil(maxCount:)` to remove expired entries and enforce a maximum count. To enforce a maximum count automatically, pass `maxCount` when creating the cache; the cache then calls `evictUntil(maxCount:)` whenever an addition takes it over that count. Additions that stay within the cache's limits remove nothing, not even expired entries.

To bound the cache by size instead, pass a `CostLimit` with a maximum total cost and a function that computes each value's cost. When an addition takes the total over the limit, the cache removes expired entries and then evicts entries in policy order until the total is within the limit. A value that costs more than the limit by itself isn't kept, and doesn't evict other entries:

```swift
let images = Cache(
    policy: .lru(threshold: 24 * 60 * 60),
    storageEngine: MemoryStorageEngine<String, Data>(),
    costLimit: CostLimit(maxCost: 50_000_000) { $0.count }
)
```

SwiftStash does not start a background timer, so `count` and `keys()` include expired entries until they're read or evicted.

## Time

A cache reads the time from its clock, which defaults to `SystemClock`, the system date. To keep the device's date setting from affecting expiration once network time is known, pass `NetworkTimeClock.shared` from the `SwiftStashNetworkTime` library, and synchronize it once early in your app's lifetime:

```swift
import SwiftStashNetworkTime

NetworkTimeClock.shared.synchronize()

let cache = Cache(
    storageEngine: MemoryStorageEngine<String, String>(),
    clock: NetworkTimeClock.shared
)
```

Synchronization uses [Kronos](https://github.com/MobileNativeFoundation/Kronos) to query NTP servers from the main run loop and finishes in the background; the clock keeps using the system date until it succeeds. When you call `synchronize()` on the main thread, a time synchronized earlier since the device started applies as soon as the call returns, unless the device's date has been changed since.

A cache used before the first synchronization follows the device's date. If that date is wrong, the cache can delete valid entries as expired. On watchOS, visionOS, and Linux, the clock always uses the system date.

When the clock moves back by more than a minute, as when a wrong device date is corrected, the cache removes the entries dated further ahead than that, since they would otherwise outlive their lifetimes. Smaller corrections keep every entry.

### Testing

Pass a `ManualClock` to test expiration and eviction without waiting for real time to pass:

```swift
let clock = ManualClock()
let cache = Cache(
    policy: .fifo(threshold: 60),
    storageEngine: MemoryStorageEngine<String, String>(),
    clock: clock
)

await cache.add("Ada", for: "current-user")
clock.advance(by: 60)
await cache.evictExpired()
```

Each `ManualClock` is independent, so tests that use separate clocks can run in parallel.

## Examples

The examples are independent, executable Swift packages:

- [Memory cache](Examples/memory-cache) - basic reads, writes, identifiable values, and count-based eviction.
- [Disk cache](Examples/disk-cache) - persistent `Codable` values with the JSON serializer.
- [Encrypted disk cache](Examples/encrypted-disk-cache) - encrypted entry files, with swift-crypto on non-Apple platforms.
- [Custom serializer](Examples/custom-serializer) - storing a custom value with a binary representation.

The [examples guide](https://modern-swift-dev.github.io/docs/swift-stash/examples/) explains each program before showing its complete source.

Run one from the repository root:

```sh
swift run --package-path Examples/memory-cache
```

## Contributing

Guides and examples live in [Documentation/Site](Documentation/Site). The [central documentation repository](https://github.com/modern-swift-dev/docs) owns the shared Astro theme, builds the guides and DocC API reference, and publishes them daily. For local builds and previews, follow the [docs README](https://github.com/modern-swift-dev/docs/blob/main/README.md).

See [CONTRIBUTING.md](CONTRIBUTING.md) for development setup, common commands, and documentation publishing instructions.

## License

SwiftStash is available under the MIT License. See [LICENSE](LICENSE).
