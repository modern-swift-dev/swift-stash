---
title: "Getting started | SwiftStash"
description: "Install SwiftStash and create an actor-isolated cache."
---

<a id="main-content"></a>

Getting started

# Put a value in the cache. Read it back with await.

Start with memory storage. Move to disk when an entry needs to survive beyond the cache actor.

## Requirements

- Swift 6.4 or later

- macOS 14, iOS 17, tvOS 17, watchOS 10, or visionOS 1 or later, or Linux

## Install {{version}}

Add SwiftStash to the package dependencies in `Package.swift`, then add its library to the dependencies of your target.

Package.swift

```swift
.package(
    url: "https://github.com/modern-swift-dev/swift-stash.git",
    from: "{{version}}"
)
```

Target dependencies

```swift
.product(name: "SwiftStash", package: "swift-stash")
```

## First cache entry

`Cache` is an actor. The cache accepts values that conform to `Sendable`. A string-backed enum gets the required `CacheKey` behavior automatically.

Swift

```swift
import SwiftStash

enum ProfileKey: String, CacheKey {
    case current
}

let storage = MemoryStorageEngine<ProfileKey, String>()
let cache = Cache(storageEngine: storage)

await cache.add("Ada", for: .current)
let currentProfile = await cache[.current]
```

## Persist entries to disk

`DiskStorageEngine` writes each entry to a named directory below the app cache directory and creates that directory when it is initialized.

Swift

```swift
let storage = DiskStorageEngine(
    directory: "profiles",
    keyType: ProfileKey.self,
    serializer: JsonDiskStorageSerializer<Profile>()
)
let cache = Cache(storageEngine: storage)
```

<a id="eviction"></a>

## Compare cache state after eviction

Choose `.fifo`, `.lifo`, or `.lru` when creating the cache. Reads never return an expired entry; reading one removes it. Call `evictExpired()` to remove all old entries, or call `evictUntil(maxCount:)` to first remove expired entries and then enforce a maximum count.

To enforce a maximum count without calling `evictUntil(maxCount:)` yourself, pass `maxCount` when creating the cache. It then evicts entries when an addition takes it over that count.

SwiftStash does not run a background timer. Place the eviction call in the workflow that knows when reducing the cache makes sense.

<a id="comparison-title"></a>

## Compare cache records before and after a count limit

This cache uses the `.lru` policy, and `concurrency` was read after both entries were added. The other entry is the least recently used, so it's evicted first. With `.fifo`, the entry added first would be evicted instead, and with `.lifo`, the entry added last.

### Before

`concurrency` A tour of Swift concurrency

`actors` Protecting state with actors

2 entries

### After `evictUntil(maxCount: 1)`

`concurrency` A tour of Swift concurrency

1 entry
