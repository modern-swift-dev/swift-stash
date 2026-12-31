---
title: "Test expiration and eviction"
description: "Move time forward with a manual clock, so tests do not wait."
group: Guides
order: 6
---

# Test expiration and eviction

A test must not sleep until an entry expires. Pass a `ManualClock` to the cache, and move the time yourself. The samples on this page use these declarations:

```swift
import Foundation
import SwiftStash
import Testing

func makeCache(
    policy: EvictionPolicy,
    clock: ManualClock,
    maxCount: Int? = nil
) -> Cache<MemoryStorageEngine<String, String>> {
    Cache(policy: policy, storageEngine: MemoryStorageEngine(), clock: clock, maxCount: maxCount)
}
```

A manual clock starts at the current date. It changes only when you call `advance(by:)` or `set(_:)`. Each clock is independent, so tests can run in parallel.

## Expire an entry

```swift
@Test func entryExpiresAfterAMinute() async {
    let clock = ManualClock()
    let cache = makeCache(policy: .fifo(threshold: 60), clock: clock)
    await cache.add("Ada", for: "current-user")

    clock.advance(by: 59)
    #expect(await cache["current-user"] == "Ada")

    clock.advance(by: 1)
    #expect(await cache["current-user"] == nil)
}
```

## Check the eviction order

Advance the clock between additions. Without that, entries have the same date, and the cache orders them by their cache keys.

```swift
@Test func leastRecentlyUsedEntryLeavesFirst() async {
    let clock = ManualClock()
    let cache = makeCache(policy: .lru(threshold: 60), clock: clock, maxCount: 2)

    await cache.add("1", for: "a")
    clock.advance(by: 1)
    await cache.add("2", for: "b")
    clock.advance(by: 1)
    _ = await cache["a"]
    clock.advance(by: 1)
    await cache.add("3", for: "c")

    #expect(await cache.keys().sorted() == ["a", "c"])
}
```

## Test what survives a relaunch

Give each test its own directory. Create a second cache on it to act as the next launch, and release the first one before.

```swift
@Test func entryIsReadFromDisk() async {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }

    func launch() -> Cache<DiskStorageEngine<String, String, TextDiskStorageSerializer>> {
        Cache(
            storageEngine: DiskStorageEngine(
                directory: directory,
                keyType: String.self,
                serializer: TextDiskStorageSerializer()
            )
        )
    }

    do {
        let cache = launch()
        await cache.add("Ada", for: "current-user")
    }

    #expect(await launch()["current-user"] == "Ada")
}
```

In the same cache, call `unloadValues()` to make the next read come from disk.

## Related

- [Clocks and time](/docs/swift-stash/documentation/clocks/)
- [Write a storage engine](/docs/swift-stash/documentation/custom-storage-engines/), such as one that fails to write
