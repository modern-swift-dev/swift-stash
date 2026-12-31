---
title: "Limit the size of a cache"
description: "Cap the number of entries or their total cost, and remove entries yourself."
group: Guides
order: 3
---

# Limit the size of a cache

A cache has no size limit unless you set one. Set a count limit when entries have about the same size. Set a cost limit when they do not.

```swift
import Foundation
import SwiftStash
```

## Cap the number of entries

```swift
let pages = Cache(
    storageEngine: MemoryStorageEngine<String, String>(),
    maxCount: 100
)
```

When an addition takes the cache over `maxCount`, the cache removes expired entries, then removes entries in the [order of its policy](/docs/swift-stash/documentation/eviction/#the-three-policies). A count of zero or less keeps no entry.

## Cap the total cost

A `CostLimit` has a maximum total cost and a function that gives the cost of one value, such as its size in bytes.

```swift
let images = Cache(
    policy: .lru(threshold: 24 * 60 * 60),
    storageEngine: MemoryStorageEngine<String, Data>(),
    costLimit: CostLimit(maxCost: 50_000_000) { $0.count }
)

await images.add(Data(count: 1_000), for: "avatar")
let cost = await images.totalCost  // 1000
```

When an addition takes the total over the limit, the cache removes expired entries, then evicts entries in policy order until the total fits. A value that costs more than the limit by itself is not kept, and it does not push other entries out. `add` still returns its entry. A negative cost counts as zero.

You can set both `maxCount` and `costLimit`.

## Remove entries yourself

Call `evictExpired()` to release expired entries, such as when your app moves to the background. Call `evictUntil(maxCount:)` to shrink a cache.

```swift
await pages.evictExpired()
let remaining = await pages.evictUntil(maxCount: 10)
```

`evictUntil(maxCount:)` removes expired entries first, and returns the number of entries left. A count of zero or less clears the cache.

## Limits and stored entries

Limits apply after an addition. Entries that a disk cache loads are not evicted until the next addition.

A disk cache stores the cost of each entry, so it does not read every value again at launch. A value that was stored without a cost limit is read when the cache loads, and its cost is then stored.

The cache also computes the cost of a value when it reads the value from disk. If your cost function has changed, the total can stay over the limit until the next addition.

**When you change the cost function, use a new directory or call `clear()`.** Stored entries keep their old costs until their values are read. If you change from bytes to kilobytes and lower the limit to match, every stored entry seems too large. The first addition would remove them all.

`unloadValues()` releases the memory of values that are on disk. It does not remove entries, so it changes no count and no cost. See [Store entries on disk](/docs/swift-stash/documentation/storing-on-disk/#release-memory).
