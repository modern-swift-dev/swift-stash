---
title: "Eviction and expiration"
description: "Know which entries expire, which ones leave a full cache first, and when the cache removes them."
group: Learn
order: 2
---

# Eviction and expiration

If you don't remove an entry yourself, it usually leaves a cache for one of two reasons. It **expires** because it is too old. It is **evicted** because the cache has more entries, or more cost, than you allow. An eviction policy controls both. You pass it when you create the cache.

## The three policies

| | Age counts from | Removed first |
| --- | --- | --- |
| FIFO | Creation | Oldest |
| LIFO | Creation | Newest |
| LRU | Last access | Least recently used |

The policies are `.fifo`, `.lifo`, and `.lru`. An entry expires when its age reaches the threshold. A full cache removes entries in the order that the last column names.

Each policy takes a `threshold` in seconds. The default policy is `.lru(threshold: 300)`. Pass `.infinity` for entries that never expire by age, such as in a cache that only has a count or cost limit.

```swift
import SwiftStash

let cache = Cache(
    policy: .lru(threshold: 10 * 60),
    storageEngine: MemoryStorageEngine<String, String>()
)
```

With LRU, each read gives the entry `threshold` more seconds. With FIFO and LIFO, reads change nothing. Adding a value for a cache key that the cache already has replaces the entry, with a new creation date.

With LIFO, the newest entry leaves first. When a LIFO cache is full, a new addition is removed at once, unless removing expired entries made room for it. LIFO suits a cache that keeps what it got first.

Entries with the same date, such as entries added in one batch, are ordered by the string value of their cache keys. FIFO and LRU remove the lowest one first. LIFO removes the highest one first.

## Give one entry its own lifetime

```swift
await cache.add("abc123", for: "session", expiresAfter: 60)
```

The entry expires after 60 seconds, or at the policy's threshold, whichever comes first. Reads never extend a lifetime, not even with LRU. A lifetime of `nil` or `.infinity` leaves the policy alone in charge. Replacing an entry also replaces its lifetime.

## What a count limit removes

```swift
await cache.add("A tour of Swift concurrency", for: "concurrency")
await cache.add("Protecting state with actors", for: "actors")
_ = await cache["concurrency"]

await cache.evictUntil(maxCount: 1)
let remaining = await cache.keys()  // ["concurrency"]
```

`"actors"` is the least recently used entry, so LRU removes it. FIFO would remove `"concurrency"`, which was added first. LIFO would remove `"actors"`, which was added last.

## When the cache removes entries

SwiftStash starts no background timer. An expired entry stays in the cache until one of these calls removes it:

| Call | What it removes |
| --- | --- |
| The subscript, `entry(for:)`, `value(for:expiresAfter:orFetch:)` | The entry that you read, if it has expired |
| `values()`, `evictExpired()` | All expired entries |
| `evictUntil(maxCount:)` | All expired entries, then more until the count fits |
| An addition that goes over `maxCount` or the cost limit | Expired entries, then more until the limits hold |

Reads never return an expired entry. An addition that stays within the limits does not remove expired entries. Until something removes them, `count`, `keys()`, `isEmpty`, and `totalCost` include them.

`contains(_:)` returns `false` for an expired entry, and leaves it in the cache.

One more case removes entries: the [device date moving back](/docs/swift-stash/documentation/clocks/#when-the-date-moves-back) by more than a minute.

## LRU access dates on disk

An LRU cache on disk also stores access dates, so that the order survives a relaunch. It does not write at each read. It stores a new access date of an entry only when the stored one is old enough: by 1% of the threshold, or by a minute when 1% is longer than that. After a relaunch, an entry can therefore expire a little early, by at most 1% of the threshold, and never more than a minute. Its stored access count can also be lower than the count in memory.

FIFO and LIFO do not write on reads.

## Related

- [Limit the size of a cache](/docs/swift-stash/documentation/limiting-size/)
- [Clocks and time](/docs/swift-stash/documentation/clocks/)
- [Test expiration and eviction](/docs/swift-stash/documentation/testing/)
