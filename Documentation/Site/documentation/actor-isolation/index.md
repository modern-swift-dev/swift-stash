---
title: "Actor isolation"
description: "Share one cache between tasks, and know what can happen between two calls."
group: Learn
order: 3
---

# Actor isolation

`Cache` is an actor. Tasks can share it without locks. Calls from outside the actor use `await`, and the cache handles one of them at a time.

## Share one cache

Create a cache once, and pass it to the code that needs it. Cache keys and values are `Sendable`, because they cross between tasks.

```swift
import SwiftStash

let cache: Cache<MemoryStorageEngine<String, Int>> = Cache(storageEngine: MemoryStorageEngine())

await withTaskGroup(of: Void.self) { group in
    for number in 1 ... 10 {
        group.addTask { await cache.add(number * number, for: "square \(number)") }
    }
}

let count = await cache.count  // 10
```

The type of a cache names its storage engine. To keep a cache in a property, write that type, as in the sample above.

With disk storage, [use one live cache for each directory](/docs/swift-stash/documentation/storing-on-disk/#use-one-cache-for-each-directory).

## Know what happens between two calls

Each method of the cache runs to completion before the next one starts. The exception is `value(for:expiresAfter:orFetch:)`, which waits for your fetch while the cache serves other calls.

Two separate calls are not one step. Another task can change the cache between them:

```swift
if await cache.contains("total") == false {
    // Another task can add "total" here.
    await cache.add(100, for: "total")
}
```

To fetch a value only once when several tasks miss it, use [`value(for:expiresAfter:orFetch:)`](/docs/swift-stash/documentation/fetching-values/).

## Where the work runs

Each cache runs on its own serial dispatch queue. Reading and writing files blocks a thread. On its own queue, that does not hold up the threads that Swift concurrency uses for other tasks.

Creating a cache does not load anything. The cache loads its entries when you first use it.

The cache calls its storage engine and serializer on that queue, one call at a time. They need no locks when a single cache uses them. So a serializer [can't be isolated to an actor](/docs/swift-stash/documentation/custom-serializers/#keep-the-serializer-off-the-main-actor).
