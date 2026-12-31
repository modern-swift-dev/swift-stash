---
title: "Getting started"
description: "Add SwiftStash to a package, cache a first value, and read it back."
group: Start
---

<a id="main-content"></a>
<a id="put-a-value-in-the-cache-read-it-back-with-await"></a>

# Getting started

<a id="requirements"></a>
<a id="install-210"></a>

Add the package, create a cache that lives in memory, and read a value back.

## Installation

Add the package to your dependencies:

```swift title="Package.swift"
.package(
    url: "https://github.com/modern-swift-dev/swift-stash.git",
    from: "{{version}}"
)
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

The package has a second library, `SwiftStashNetworkTime`. Add it only if you [expire entries with network time](/docs/swift-stash/documentation/network-time/).

<a id="first-cache-entry"></a>

## Cache a first value

A cache has one type of cache key and one type of value. A string-backed enum is a good cache key when you know the keys in advance. The values must be `Sendable`.

```swift
import SwiftStash

enum ProfileKey: String, CacheKey {
    case current
}

let cache = Cache(storageEngine: MemoryStorageEngine<ProfileKey, String>())

await cache.add("Ada", for: .current)
let currentProfile = await cache[.current]
```

`Cache` is an actor, so calls from outside it use `await`. A read returns `nil` when the cache has no entry for the cache key, or when the entry has expired.

<a id="eviction"></a>
<a id="compare-cache-state-after-eviction"></a>
<a id="comparison-title"></a>
<a id="compare-cache-records-before-and-after-a-count-limit"></a>
<a id="before"></a>
<a id="after-evictuntilmaxcount-1"></a>

## Know when the value expires

This cache uses the default [eviction policy](/docs/swift-stash/documentation/eviction/): LRU with a threshold of 300 seconds. An entry that nothing reads for five minutes expires. To keep entries longer, pass another policy:

```swift
let longerLived = Cache(
    policy: .lru(threshold: 24 * 60 * 60),
    storageEngine: MemoryStorageEngine<ProfileKey, String>()
)
```

<a id="persist-entries-to-disk"></a>

## Next steps

- [Memory and disk storage](/docs/swift-stash/documentation/storage-engines/): keep entries for the next launch.
- [Add, read, and remove entries](/docs/swift-stash/documentation/reading-and-writing/)
- [Fetch a value on a miss](/docs/swift-stash/documentation/fetching-values/)
