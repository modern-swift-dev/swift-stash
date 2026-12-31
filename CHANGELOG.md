# Changelog

All notable changes to SwiftStash are documented in this file. The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project follows [Semantic Versioning](https://semver.org/).

## [3.0.0] - 2026-12-30

### Changed

- The website has a guide for each task, and pages on storage engines, eviction, clocks, and testing. The README is shorter and links to them.
- A custom storage engine that returns entry metadata from `loadMetadata()` without implementing `loadValue(for:)` stops the process, with a message in debug builds, the first time the cache needs a value. Before, every value was silently lost. The documentation of `StorageEngine` now covers the rules a cache relies on.
- A lifetime or an eviction policy threshold that isn't a number stops the process, with a message in debug builds. Before, it meant that entries never expired. Combining the writing options `.atomic` and `.withoutOverwriting` now stops the process when the engine is created, instead of on its first write.
- When you call `NetworkTimeClock.synchronize()` on the main thread, a time synchronized earlier since the device started applies as soon as the call returns, instead of in a later main-queue block, unless the device's date has been changed since. Before, a cache used right after the call could delete valid entries because of a wrong device date.
- The documentation tells you to use one live cache per storage directory. It used to say that engines with the same configuration could use one directory at the same time, but their caches can lose or bring back each other's entries. Nothing changes at run time.
- **Breaking:** `DiskStorageSerializer` inherits from `SendableMetatype`, so a serializer isolated to an actor no longer compiles. The cache calls serializers on its own queue, so such a serializer already crashed or ran with a data race. Remove `@MainActor` from a serializer marked with it. In a target that isolates code to the main actor by default, change an extension that adds the conformance to a `nonisolated extension`.

### Fixed

- When the entry header length stored in an entry file was damaged, updating the entry could write hundreds of megabytes over its value, and on 32-bit watchOS stop the process. The engine now treats such a file as damaged.
- A cache with a cost limit read every value stored without a cost each time it was created, to compute its cost. It now stores the computed cost, so only the first launch reads those values.
- An addition that evicted two or more entries sorted every entry in the cache, which took about nine times as long as evicting one. Evicting a few entries now takes a few passes over the entries. Adding many values whose costs sum past `Int.max` no longer takes quadratic time.
- An entry file from an earlier release that couldn't be read when the cache was first used, such as while the device was locked, was forgotten, so its entry returned after its key was removed or replaced. `DiskStorageEngine` now deletes such a file once it can read it, and tries again to delete files it couldn't delete.
- `DiskStorageEngine` now logs when it can't list its directory or delete an entry file.
- When a write was interrupted, such as when the system stopped the app, a temporary file holding the entry could stay on disk, even after `clear()`. `DiskStorageEngine` now writes its temporary files in the storage directory, and `clear()` removes them.
- When the first network time response was lost, `NetworkTimeClock` kept using the system date until the whole synchronization ended, many seconds later. It now uses the time within about a second of the next response.
- When an entry file was missing, as after the system purged caches, and a read failed to write it again, `Cache.unloadValues()` dropped the only copy of the value. The value now stays in memory until a later write succeeds.
- The example packages failed to build from a checkout in a folder not named `swift-stash`, such as a ZIP download. The disk examples also said they loaded a value from disk while it was still in memory; they now read it from disk.
- Reading `NetworkTimeClock.now` at the moment the system date changed could stop the process or return a time off by the whole change. The clock now measures elapsed time with `CLOCK_MONOTONIC_RAW`, which doesn't depend on the system date.
- Two unequal cache keys with canonically equivalent strings, such as custom keys compared byte by byte, share an entry file, and reading one could return the other's value from disk. Such a read now returns `nil`.
- After an equal cache key with another spelling replaced an entry, `Cache.keys()` returned the old spelling.
- `TextDiskStorageSerializer` stored strings that its encoding changes without reporting an error, so they came back different from disk: text starting with a byte order mark in UTF-8, and some text in encodings such as non-lossy ASCII and Shift JIS. It now rejects them with `unrepresentableValue(encoding:)`, so the cache keeps them in memory only.
- The [Encrypting entries on disk](https://modern-swift-dev.github.io/docs/swift-stash/documentation/encrypting-entries-on-disk/) guide didn't say that changing the encryption key while the old cache is alive stops the process, or that entry files can be copied between directories that share an encryption key. It now shows how to release the old cache first, and recommends a separate encryption key for each directory.
- Callers that joined a fetch in `Cache.value(for:expiresAfter:orFetch:)` could resume before the caller that started it. After a successful fetch, the cache then still reported the value missing; after a failed one, an immediate retry got the old error back without running its own fetch. The first caller to resume now adds the value or ends the failed fetch.
- In a cache with a maximum count of zero, adding a value stopped calls for other keys from sharing the fetches in progress.
- After a cache's clock moved back, as when a device date set ahead was corrected, a full FIFO or LRU cache evicted every new entry, and entries dated ahead outlived their lifetimes. The cache now removes entries dated more than a minute ahead of its clock, and keeps its order through smaller corrections.
- The README and guides told package authors to add `"SwiftStash"` to their target's dependencies, which Swift Package Manager doesn't resolve. They now show `.product(name: "SwiftStash", package: "swift-stash")`.
- The documentation said the cache removes expired entries after every addition. It removes them only when an addition exceeds the cache's maximum count or cost limit.
- A custom serializer in a target that isolates code to the main actor by default, as Xcode's app template does, crashed or ran with a data race when the cache called it. The compiler now leaves a serializer that conforms in its type's declaration nonisolated, without changes to its code.

## [2.1.0] - 2026-12-24

### Changed

- SwiftStash requires Swift 6.4.

## [2.0.1] - 2026-12-21

### Fixed

- When storage failed to persist a value, such as on a full disk, unloading values under memory pressure or reloading the cache returned the value it had replaced, or lost the entry. The cache now keeps values that weren't persisted in memory, and deletes the stored value they replace.
- `Cache.remove(_:)` did nothing for a key whose entry file the cache couldn't open earlier, such as while the device was locked, so the entry returned when the cache was next created. It now always deletes the key's stored entry.
- A value fetched by `Cache.value(for:expiresAfter:orFetch:)` replaced a newer value added during the fetch, and was added even when its key was removed or the cache was cleared during the fetch. Such a value is now returned to its callers without being added.
- `DiskStorageEngine` deleted entry files after temporary read errors, such as when the process had too many files open. It now deletes only files whose contents are damaged or can't be decrypted, decoded, or deserialized.
- Adding a value that costs more than a cache's cost limit by itself evicted every other entry with the FIFO and LRU policies. Only the oversized value is now evicted.
- Each addition to a cache at its maximum count or cost sorted every entry, even to evict only one. Evicting one entry now takes a single pass, about nine times faster in a cache of 10,000 entries.
- Entries added with `expiresAfter: .infinity` were never persisted to disk. An infinite lifetime now means the entry has no expiration date of its own.
- `DiskStorageEngine` wrote full error descriptions to its log, which could reveal parts of stored data, such as the dictionary keys in a decoding error. The log now shows an error's type and code, and on Apple platforms marks its details private.

## [2.0.0] - 2026-10-31

### Added

- `Cache.value(for:expiresAfter:orFetch:)`, which returns a cached value or fetches, adds, and returns it. Concurrent calls for the same key share one fetch, and a fetch that throws adds nothing.
- `DiskStorageEngine.init(directory:keyType:serializer:options:encryptionKey:)` with a directory `URL`, to store entries outside the app cache directory, such as in Application Support or an app group container.
- `CacheClock`, a protocol for the cache's source of time, and a `clock` parameter on `Cache.init`.
- `ManualClock`, an independent clock for testing expiration and eviction.
- `SystemClock`, the default clock, which reads the system date.
- `Cache.contains(_:)`, which checks for an unexpired entry without recording an access.
- A `maxCount` parameter on `Cache.init` that evicts down to a maximum entry count after each addition.
- `TextDiskStorageSerializer`, a non-generic replacement for `StringDiskStorageSerializer`.
- An `accessCount` parameter on `CacheEntry.init(key:value:creation:lastAccess:)`.
- CI coverage for Swift 6.0, the example packages, and tests on tvOS, watchOS, and visionOS simulators.
- Per-entry lifetimes: an `expiresAfter` parameter on the `add` methods, and `CacheEntry.expiration`. An entry expires at its own expiration date or at the policy's threshold, whichever comes first. Disk storage persists the expiration.
- Cost limits: a `costLimit` parameter on `Cache.init` takes a maximum total cost and a function that computes each value's cost. The cache evicts entries in policy order after each addition to stay within the limit. `Cache.totalCost` and `CacheEntry.cost` report the costs.
- An encrypted disk cache example. On Linux, apps add swift-crypto to their own package to create a `SymmetricKey`; SwiftStash doesn't re-export it.
- `DiskStorageEngine.init(directory:keyType:serializer:options:encryptionKey:)`, which takes writing options for a typed key without spelling out the engine's generic parameters.
- Entry file encryption: every `DiskStorageEngine` initializer accepts an optional `encryptionKey`. With one, each entry file is encrypted with AES-256-GCM, including its cache key and entry metadata, and named with a keyed hash of its cache key. SwiftStash doesn't create or store encryption keys; the app supplies its own. An encryption key shorter than 256 bits stops the process. The [Encrypting entries on disk](https://modern-swift-dev.github.io/docs/swift-stash/documentation/encrypting-entries-on-disk/) guide covers the threat model, recommended practices, and sample code for storing an encryption key in the Keychain.
- Lazy loading: a cache backed by `DiskStorageEngine` reads only entry metadata when it's created and reads each value on first use. `Cache.unloadValues()` releases loaded values from memory, and on Apple platforms the cache calls it whenever the system reports memory pressure. Custom storage engines can opt in by implementing the new `StorageEngine` requirements `loadMetadata()` and `loadValue(for:)`, which have default implementations, and returning `CacheEntryMetadata`. When `loadValue(for:)` returns `nil`, the cache forgets the entry without deleting it from storage, so engines remove stored entries they can't read.

### Changed

- **Breaking:** `NetworkTimeClock` moved to a new `SwiftStashNetworkTime` library, so only apps that use network time link Kronos. Swift Package Manager still downloads it for every package that depends on SwiftStash. Caches now default to `SystemClock`, a new clock that reads the system date; to keep network time, add the library, `import SwiftStashNetworkTime`, and pass `clock: NetworkTimeClock.shared`. `CacheEntry.init(key:value:)` uses the system date.
- An addition persists its entries after enforcing the cache's maximum count and cost, so entries evicted as they're added, such as a value over the cost limit, are no longer written to storage and deleted again.
- LRU caches persist an entry's access at most once every 1% of the policy's threshold, and at most once a minute, instead of on every read, so frequently read entries no longer write to disk on each read. An entry reloaded from storage can expire up to 1% of the threshold early, and its persisted access count can trail the in-memory count.
- **Breaking:** `StorageEngine.delete(forKey:)` is a requirement without a default implementation, so an engine that loads values on demand can't silently keep the entries a cache removes. Engines that don't load values on demand can implement it like `delete(_:)`.
- **Breaking:** `Cache` has a single generic parameter, its storage engine. Replace `Cache<Engine, Value>` with `Cache<Engine>`; the value type is available as `Cache.CacheType`.
- Reads (the subscript, `entry(for:)`, and `values()`) no longer return expired entries; reading one removes it.
- Caches with the FIFO or LIFO policy no longer persist an access on every read. LRU caches still do.
- `Cache.init` is synchronous. Existing `await Cache(...)` calls still compile, with a warning.
- `DiskStorageEngine` creates its named directory during initialization.
- `DiskStorageEngine.clear()` removes only `.cache_entry` files, leaving other files in the directory.
- `DiskStorageEngine` stores each entry's access count. Older releases ignore it; entries they wrote load with a count of zero.
- Processes without a bundle identifier, such as command-line tools, store disk entries under their process name instead of a shared `app-cache-cache` directory. Entries they stored before are no longer found.
- Disk entry filenames are SHA-256 hashes on every platform. Linux uses swift-crypto, a new dependency on non-Apple platforms. Existing entries are renamed when loaded.
- Eviction breaks ties between equal dates by key, so the order no longer varies between runs.
- The minimum macOS version is 14.
- swift-docc-plugin is required from 1.5.0 instead of exactly 1.5.0.
- `EvictionPolicy` is a top-level `Sendable`, `Equatable` enum. `Cache.EvictionPolicy` remains as an alias.
- `values()` no longer records an access to each entry, so it doesn't change LRU order or lifetimes.
- Disk entry files hold a small metadata header followed by the raw serialized value, instead of pretty-printed JSON with a base64-encoded value, so they take about a quarter less space. Files from earlier releases are rewritten in the new format when loaded; earlier releases can't read the new format.
- With the LRU policy, a read updates only the metadata header of its disk entry file instead of rewriting the value. Storage engines can support this by implementing the new `StorageEngine.persistMetadata(_:)` requirement, which has a default implementation.
- Each cache runs on its own serial dispatch queue, so storage engine I/O no longer blocks a thread of Swift's cooperative pool. Creating a cache no longer loads its entries; it loads them on that queue when first used.

### Removed

These are breaking changes. Each removed API has a replacement:

- `MonotonicClock` is renamed `NetworkTimeClock`. Its test controls (`set(unixTimestamp:)`, `reset(...)`, and `tick(...)`) are removed; pass a `ManualClock` to the cache instead.
- `Date.monotonic` and `Date.timeIntervalSinceMonotonic` are removed; use `NetworkTimeClock.shared.now`.
- `Cache.init(policy:storagePolicy:clock:)` is renamed `init(policy:storageEngine:clock:)`.
- `Cache.evictUntil(maxNbItems:)` is renamed `evictUntil(maxCount:)`.
- `CacheableDataType` is removed; use `Sendable`.
- The `Cache` subscript setter is removed, since code outside the cache can't call it. Use `add(_:for:expiresAfter:)` and `remove(_:)`.
- `StringDiskStorageSerializer<NSString>` is replaced by `TextDiskStorageSerializer`, and `StringDiskStorageSerializerError` is renamed `TextDiskStorageSerializerError`.
- Android and Windows are no longer supported. The package no longer declares dependencies for them, and they were never built or tested.

### Fixed

- `DiskStorageEngine` deleted every entry when loading a directory whose path goes through a symbolic link, such as `/var` on Apple platforms. Directory listings resolve the link, so each entry file looked like a legacy copy of itself, and the engine rewrote it and then removed it. The engine now lists entry files by name.
- A cache's total cost could overflow and stop the process when costs summed past `Int.max`. `totalCost` now saturates at `Int.max`. Negative costs read from storage count as zero.
- `DiskStorageEngine` reported the errors it recovers from nowhere on Linux. It now writes them to standard error there, and on Apple platforms logs them with the `SwiftStash` subsystem and `DiskStorageEngine` category instead of the default log.
- `NetworkTimeClock.now` read Kronos's state from each cache's queue while Kronos updated it on the main thread, a data race. The clock now reads Kronos only on the main thread and advances the synchronized date with a monotonic clock. `synchronize()` starts synchronization on the main queue.
- `DiskStorageEngine` recreates its directory when a write finds it removed, for example by the system purging caches. Before, the engine stopped persisting entries until the app relaunched.
- Two `DiskStorageEngine` instances with different key types, value types, serializers, or encryption keys could share a directory and delete each other's entry files as unreadable. Creating an engine for a directory that a live engine with another configuration uses now stops the process. Engines with the same configuration can still share a directory.
- `DiskStorageEngine` no longer deletes entry files it can't open, such as files written with `.completeFileProtection` and read while the device is locked. It leaves them in place, and a cache treats their entries as missing.
- Keys longer than about 190 bytes could not be persisted on Linux, because their filenames exceeded the file-system limit.
- `DiskStorageEngine.persist(_:)` produced an unused-result warning.

## [1.1.1] - 2026-09-05

### Fixed

- Every read API persists the entry's access time.
- Disk storage honors the configured writing options.
- Disk timestamps keep fractional seconds. Older releases can't read the new numeric format.
- Unicode-equivalent disk keys share one file, and entries stored under earlier spellings are migrated.
- `StringDiskStorageSerializer` throws when a string can't be represented in its encoding.

### Changed

- `CacheEntry.value` is no longer optional.
- Expired entries are found with a linear scan instead of a sort.

## [1.1.0] - 2026-08-20

### Added

- Typed cache keys through the `CacheKey` protocol.

## [1.0.0] - 2026-08-19

Initial release.

[3.0.0]: https://github.com/modern-swift-dev/swift-stash/compare/2.1.0...3.0.0
[2.1.0]: https://github.com/modern-swift-dev/swift-stash/compare/2.0.1...2.1.0
[2.0.1]: https://github.com/modern-swift-dev/swift-stash/compare/2.0.0...2.0.1
[2.0.0]: https://github.com/modern-swift-dev/swift-stash/compare/1.1.1...2.0.0
[1.1.1]: https://github.com/modern-swift-dev/swift-stash/compare/1.1.0...1.1.1
[1.1.0]: https://github.com/modern-swift-dev/swift-stash/compare/1.0.0...1.1.0
[1.0.0]: https://github.com/modern-swift-dev/swift-stash/releases/tag/1.0.0
