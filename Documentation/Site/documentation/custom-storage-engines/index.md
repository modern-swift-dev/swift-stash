---
title: "Write a storage engine"
description: "Persist entries in your own storage by conforming to StorageEngine."
group: Guides
order: 9
---

# Write a storage engine

Write a `StorageEngine` when entries must go somewhere other than memory or files, such as a database. To change only the format of the files, [write a serializer](/docs/swift-stash/documentation/custom-serializers/) instead.

## Implement the required methods

This engine keeps entries in a dictionary. Replace the dictionary with your storage.

```swift
import SwiftStash

final class DictionaryStorageEngine<KeyType: CacheKey, StoredType: Sendable>: StorageEngine {
    private var entries: [KeyType: CacheEntry<KeyType, StoredType>] = [:]

    func load() -> [CacheEntry<KeyType, StoredType>] {
        Array(entries.values)
    }

    func persist(_ entry: CacheEntry<KeyType, StoredType>) -> Bool {
        entries[entry.key] = entry
        return true
    }

    func delete(_ entry: CacheEntry<KeyType, StoredType>) {
        delete(forKey: entry.key)
    }

    func delete(forKey key: KeyType) {
        entries[key] = nil
    }

    func clear() {
        entries.removeAll()
    }
}

let cache = Cache(storageEngine: DictionaryStorageEngine<String, String>())
await cache.add("Ada", for: "current-user")
```

## Follow the rules of the cache

- A cache calls its engine on its own queue, one call at a time. An engine that a single cache uses needs no locks, and its methods can block.
- `load()` runs once, when the cache is first used.
- `persist(_:)` returns `false` when it fails. Keep the older entry for that cache key.
- `delete` calls can name an entry that was never stored. Do nothing then.

## Load values on demand

By default, the cache reads every entry with `load()`. To read values only when the cache needs them, implement three more methods:

| Method | What it does |
| --- | --- |
| `loadMetadata()` | Returns the entry metadata of all stored entries, without values |
| `loadValue(for:)` | Returns one value, or `nil` when it is missing or can't be read |
| `persistMetadata(_:)` | Stores new entry metadata without writing the value again |

**Use the exact signatures.** These methods have default implementations. A method with a slightly different signature compiles without a warning, and the cache never calls it. An engine that returns metadata and has no matching `loadValue(for:)` stops the process.

The [`StorageEngine` reference](/docs/swift-stash/api/documentation/swiftstash/storageengine/) gives the signatures, the order of the calls, and what each method must do.
