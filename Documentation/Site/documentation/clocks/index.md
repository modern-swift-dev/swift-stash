---
title: "Clocks and time"
description: "How a cache reads the time, and what happens when the device date changes."
group: Learn
order: 4
---

# Clocks and time

A cache reads the time from its clock. It uses the clock to date entries and accesses, and to decide which entries have expired.

| Clock | Time it reads | Use it |
| --- | --- | --- |
| `SystemClock` | The system date | By default |
| `NetworkTimeClock` | Network time, once synchronized | When the [device's date setting must not change expiration](/docs/swift-stash/documentation/network-time/) |
| `ManualClock` | The date that you set | In [tests](/docs/swift-stash/documentation/testing/) |

## The system date can change

`SystemClock` follows the date of the device. A person can change that date, and the system can correct it.

- **The date moves forward.** Entries look older, and can expire early.
- **The date moves back.** Entries look younger. The next section says what the cache does.

## When the date moves back

The cache notices at its next addition, read, `contains(_:)`, or eviction.

- **By a minute or less.** The cache keeps its entries. It gives new entries and accesses dates slightly after its latest one, until the clock catches up. The eviction order stays correct.
- **By more than a minute.** The cache removes the entries that are now dated more than a minute in the future. It checks the creation date, and with LRU also the last access date. Without this, such entries would outlive their lifetimes.

Entries that are older than the new date stay. Their age now looks smaller, so they can live longer than you asked. If that matters, use [network time](/docs/swift-stash/documentation/network-time/).

## Use your own clock

A clock is a `Sendable` type with a `now` property. Pass it when you create the cache:

```swift
import Foundation
import SwiftStash

struct ServerClock: CacheClock {
    /// How far the server's time is from the device's time, in seconds.
    let offset: TimeInterval

    var now: Date {
        Date().addingTimeInterval(offset)
    }
}

let cache = Cache(
    storageEngine: MemoryStorageEngine<String, String>(),
    clock: ServerClock(offset: 2.5)
)
```

The cache reads `now` from its own queue, so reading it must be safe from any thread.
