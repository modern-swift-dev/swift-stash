---
title: "Memory and disk storage"
description: "Compare the memory and disk storage engines, and pick the one your values need."
group: Learn
order: 1
---

# Memory and disk storage

A cache always knows its entries and their age. Its storage engine decides where their values are. Pick the engine when you create the cache.

| | `MemoryStorageEngine` | `DiskStorageEngine` |
| --- | --- | --- |
| After the app restarts | The cache is empty | The cache loads the stored entries |
| Your value type needs | `Sendable` | `Sendable`, and a serializer |
| Values in memory | All of them, until their entries leave the cache | Each one after its first use. The cache can release them. |
| When memory is low | The values stay | On Apple platforms, the cache releases the values that are on disk |
| What can fail | Nothing | A write or a read of a file |
| Encryption | Not available | Optional, with your encryption key |
| Setup | None | A directory and a serializer |

Use **memory storage** when you can get each value again at little cost, or when a value must not reach the disk.

Use **disk storage** when getting a value again is slow or costs network data, so that the next launch should have it. It also helps with large values, because the cache reads each one when you need it, and can release it again.

## Keep entries in memory

`MemoryStorageEngine` stores nothing. Entries last until something removes them, or until you release the cache.

<!-- include: Examples/memory-cache/Sources/MemoryCacheExample/main.swift -->

The values of this example are `Identifiable`, and their ID has the type of the cache key. `add(_:)` then uses the ID as the cache key.

## Keep entries on disk

`DiskStorageEngine` writes each entry to its own file. A serializer converts your values to bytes and back.

```swift
import SwiftStash

struct Profile: Codable, Sendable {
    let name: String
}

let cache = Cache(
    storageEngine: DiskStorageEngine(
        directory: "profiles",
        serializer: JsonDiskStorageSerializer<Profile>()
    )
)

await cache.add(Profile(name: "Ada"), for: "current-user")
```

A stored entry still expires. The default threshold of 300 seconds applies to disk storage too, so give a disk cache a threshold that covers the time between two launches.

[Store entries on disk](/docs/swift-stash/documentation/storing-on-disk/) covers serializers, the location of the files, and failures.

## Store entries somewhere else

To use another kind of storage, [write a storage engine](/docs/swift-stash/documentation/custom-storage-engines/).
