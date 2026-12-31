---
title: "SwiftStash"
description: "Keep values that are slow to fetch or compute in an actor-isolated cache, in memory or on disk."
---

<a id="main-content"></a>
<a id="latest-release"></a>
<a id="release-title"></a>
<a id="210"></a>
<a id="install-210"></a>
<a id="built-as-a-swift-package"></a>
<a id="mit-source-on-github"></a>
<a id="documentation"></a>
<a id="api-reference"></a>

Some values are slow to get: a profile from a server, a resized image, the result of a long computation. An app wants to keep them and use them again. A dictionary can hold them, but it grows without limit, its values never get old, and it is empty at the next launch. Sharing it between tasks takes more code.

SwiftStash is a cache for these values. `Cache` is an actor, so tasks can share it. You choose how long a value stays fresh, which entries leave first when the cache is full, and whether entries stay in memory or are also written to disk.

<a id="cache-swift-values-inside-an-actor"></a>
<a id="store-and-read-a-value-through-the-actor"></a>

```swift
import SwiftStash

let cache = Cache(
    policy: .lru(threshold: 5 * 60),
    storageEngine: MemoryStorageEngine<String, String>()
)

await cache.add("Ada", for: "current-user")
let name = await cache["current-user"]
```

## When not to use it

- **You can't get the value again.** A cache removes entries. They expire, limits evict them, a disk write can fail, and the system can purge the caches directory. Keep the only copy of anything in a database or a file.
- **The server's cache headers must decide what stays.** For HTTP responses that you load with `URLSession`, use `URLCache`.
- **You want the system to drop objects when memory is low, and nothing more.** `NSCache` does that. SwiftStash releases values under memory pressure only when it can [read them from disk again](/docs/swift-stash/documentation/storage-engines/).
- **Several processes share the data,** such as an app and its extension. SwiftStash does not coordinate between processes.
- **The value is a secret,** such as a password or a token that you must keep. Use the Keychain.

<a id="choose-storage-and-control-eviction"></a>
<a id="actor-isolation"></a>
<a id="explicit-eviction"></a>
<a id="storage-you-choose"></a>

## Compared with NSCache and URLCache

| | `NSCache` | `URLCache` | SwiftStash |
| --- | --- | --- | --- |
| What it holds | Objects, by object key | Responses to URL requests | `Sendable` values, by a [typed cache key](/docs/swift-stash/documentation/reading-and-writing/#choose-the-type-of-the-cache-key) |
| Where | Memory | Memory and disk | Memory, disk, or [your own storage](/docs/swift-stash/documentation/custom-storage-engines/) |
| Expiration | None | Follows HTTP caching rules | An age for all entries, and a lifetime for one entry |
| Which entry leaves first | Not guaranteed | You can't choose | [FIFO, LIFO, or LRU](/docs/swift-stash/documentation/eviction/) |
| Limits | Count and cost, not strict | Bytes in memory and on disk | [Count and cost](/docs/swift-stash/documentation/limiting-size/), applied after each addition |
| Concurrency | Thread-safe | Thread-safe | [An actor](/docs/swift-stash/documentation/actor-isolation/), so calls use `await` |
| Encryption | None | No key of your own | [Optional, with your encryption key](/docs/swift-stash/documentation/encrypting-entries-on-disk/) |

<a id="comparison-title"></a>
<a id="an-explicit-eviction-changes-the-cache"></a>
<a id="before"></a>
<a id="after-evictuntilmaxcount-1"></a>

## Next steps

- [Get started](/docs/swift-stash/documentation/getting-started/): add the package and cache a first value.
- [Memory and disk storage](/docs/swift-stash/documentation/storage-engines/): decide whether entries outlive the app.
- [Eviction and expiration](/docs/swift-stash/documentation/eviction/): know when a value leaves the cache.
- [Fetch a value on a miss](/docs/swift-stash/documentation/fetching-values/): load a value once, even when many tasks ask for it.
