---
title: "Fetch a value on a miss"
description: "Return the cached value, or fetch it once, even when many tasks ask at the same time."
group: Guides
order: 2
---

# Fetch a value on a miss

Most callers want the cached value, and a new one when there is none. `value(for:expiresAfter:orFetch:)` does both. The samples on this page use these declarations:

```swift
import SwiftStash

struct Profile: Sendable {
    let name: String
}

struct API: Sendable {
    func profile(for userID: String) async throws -> Profile {
        Profile(name: "Ada")
    }
}

let api = API()
let cache = Cache(storageEngine: MemoryStorageEngine<String, Profile>())
```

## Read through the cache

```swift
let profile = try await cache.value(for: "user-1", expiresAfter: 600) {
    try await api.profile(for: "user-1")
}
```

When the cache holds a value that has not expired, it returns it and records an access. Otherwise it runs your closure, adds the result, and returns it.

## Concurrent calls share one fetch

While a fetch runs, other calls for the same cache key wait for it. They receive its value or its error.

```swift
func loadProfile() async throws -> Profile {
    try await cache.value(for: "user-2") {
        try await api.profile(for: "user-2")
    }
}

async let first = loadProfile()
async let second = loadProfile()
let profiles = try await [first, second]  // One fetch.
```

A call that joins a fetch uses the `expiresAfter` of the call that started it.

## Errors and cancellation

- A fetch that throws adds nothing. The next call starts a new fetch.
- Cancelling a caller does not cancel the fetch, because other callers can wait for it. The cancelled caller also waits until the fetch ends.

## Changes during a fetch

Your own changes are newer than the fetch. If you add or remove the cache key, or clear the cache, while a fetch runs, its callers still receive the fetched value. The cache does not add it, and later calls do not wait for it.

## One rule

A fetch must not ask the same cache for its own cache key. It would wait for itself and never finish.
