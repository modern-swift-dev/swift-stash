---
title: "Expire entries with network time"
description: "Decide whether your app needs network time, and synchronize the network time clock."
group: Guides
order: 7
---

# Expire entries with network time

A cache uses the system date by default. The `SwiftStashNetworkTime` library has `NetworkTimeClock`, which gets the time from network time (NTP) servers.

## Decide whether you need it

With the system date, the date of the device decides when entries expire. A date that is set ahead expires them early. A date that is set back can [make them live longer](/docs/swift-stash/documentation/clocks/#when-the-date-moves-back).

Use network time when one of these is true:

- **The lifetime is a rule of your app,** such as an offer that ends or temporary access, and changing the device date should not extend it.
- **A wrong device date should not delete your entries,** for example when they are slow to fetch.

The system date is enough when expiration only keeps data fresh, and an early or late fetch does no harm.

Network time is not a security control. The clock follows the device date until it has synchronized, and it does not tell you whether it has. Let a server enforce what must be enforced.

| Platform | Time that `NetworkTimeClock` reads |
| --- | --- |
| iOS, macOS, tvOS, Mac Catalyst | Network time after synchronization, the system date before |
| watchOS, visionOS, Linux | Always the system date |

## Add the library

```swift title="Package.swift"
.product(name: "SwiftStashNetworkTime", package: "swift-stash")
```

The library uses [Kronos](https://github.com/MobileNativeFoundation/Kronos). Your app links Kronos only if it adds this library. Swift Package Manager downloads it in both cases.

## Synchronize early

Call `synchronize()` once, early in the life of your app, before you use a cache with this clock.

```swift
import SwiftStash
import SwiftStashNetworkTime

NetworkTimeClock.shared.synchronize()

let cache = Cache(
    policy: .fifo(threshold: 24 * 60 * 60),
    storageEngine: MemoryStorageEngine<String, String>(),
    clock: NetworkTimeClock.shared
)
```

`synchronize()` returns at once. It asks `time.apple.com` from the main run loop, and finishes in the background. A new time applies within about a second of the first answer.

The clock can know a time from an earlier synchronization since the device started. When you call `synchronize()` on the main thread, that time applies as soon as the call returns, unless the device date has changed since.

A cache that you use before the first synchronization follows the device date. If that date is wrong, the cache can delete valid entries as expired.

To test code that depends on time, pass a [`ManualClock`](/docs/swift-stash/documentation/testing/) instead.
