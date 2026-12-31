---
title: "Add, read, and remove entries"
description: "Put values in a cache, read them with or without recording an access, and remove them."
group: Guides
order: 1
---

# Add, read, and remove entries

These are the calls that you use most. The samples on this page use this cache:

```swift
import SwiftStash

struct Article: Identifiable, Sendable {
    let id: String
    let title: String
}

let cache = Cache(storageEngine: MemoryStorageEngine<String, Article>())
let article = Article(id: "actors", title: "Protecting state with actors")
```

## Add a value

```swift
await cache.add(article, for: "featured")
```

An addition replaces the entry that has the same cache key.

When the values are `Identifiable` and their ID has the type of the cache key, you can leave the cache key out:

```swift
await cache.add(article)  // The cache key is "actors".
```

To expire one entry early, pass [`expiresAfter`](/docs/swift-stash/documentation/eviction/#give-one-entry-its-own-lifetime):

```swift
await cache.add(article, for: "breaking-news", expiresAfter: 60)
```

Add several values with one call. They all get the same creation date:

```swift
await cache.add([
    ("first", article),
    ("second", article)
])
```

## Read a value

The subscript returns the value, or `nil`. `entry(for:)` returns the value with its entry metadata. Both record an access, which matters to the [LRU policy](/docs/swift-stash/documentation/eviction/).

```swift
let title = await cache["actors"]?.title

if let entry = await cache.entry(for: "actors") {
    print(entry.creation, entry.lastAccess, entry.accessCount)
}
```

An entry has these properties: `key`, `value`, `creation`, `lastAccess`, `accessCount`, `expiration`, and `cost`.

## Look without recording an access

```swift
let isCached = await cache.contains("actors")  // Does not read the value from disk.
let articles = await cache.values()            // All values that have not expired.
let cacheKeys = await cache.keys()
let count = await cache.count
```

`values()` and `keys()` return their results in no particular order. `keys()`, `count`, and `isEmpty` can include [expired entries](/docs/swift-stash/documentation/eviction/#when-the-cache-removes-entries).

## Remove entries

```swift
await cache.remove("actors")
await cache.clear()
```

`remove(_:)` also removes the stored entry when the cache holds none for that cache key. `clear()` removes every entry, from memory and from storage.

## Choose the type of the cache key

`String` is a cache key. A string-backed enum is a cache key with no extra code:

```swift
enum ProfileKey: String, CacheKey {
    case current
    case selected
}
```

For another type, give it a string form and a way back from that string:

```swift
struct ImageKey: CacheKey {
    let number: Int

    var stringValue: String {
        String(number)
    }

    init(number: Int) {
        self.number = number
    }

    init?(stringValue: String) {
        guard let number = Int(stringValue) else {
            return nil
        }
        self.number = number
    }
}
```

The string form must be lossless, because disk storage saves it:

- Disk storage deletes an entry whose string it can't turn back into a cache key. If you remove or rename an enum case, its stored entry is gone.
- Cache keys whose strings are canonically equivalent, such as "é" written as one or two Unicode scalars, must be equal. They share one entry file, so if they are not equal, only the entry added last is stored.
