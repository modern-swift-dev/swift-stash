---
title: "Store entries on disk"
description: "Keep entries for the next launch, choose where the files go, and know what happens when a file fails."
group: Guides
order: 4
---

# Store entries on disk

Use `DiskStorageEngine` when entries must still be there at the next launch. The samples on this page use these declarations:

```swift
import Foundation
import SwiftStash

struct Profile: Codable, Sendable {
    let name: String
}

enum ProfileKey: String, CacheKey {
    case current
}
```

## Create the cache

Give the engine a directory and a serializer. Pass `keyType:` when the cache keys are not strings, or when you give the engine a directory URL.

```swift
let cache = Cache(
    policy: .lru(threshold: 7 * 24 * 60 * 60),
    storageEngine: DiskStorageEngine(
        directory: "profiles",
        keyType: ProfileKey.self,
        serializer: JsonDiskStorageSerializer<Profile>()
    )
)

await cache.add(Profile(name: "Ada"), for: .current)
```

The engine creates the directory when you create the engine. If something removes the directory, the next write creates it again.

## Choose a serializer

| Serializer | Values | Notes |
| --- | --- | --- |
| `JsonDiskStorageSerializer` | `Codable` types | Takes your own `JSONEncoder` and `JSONDecoder` |
| `TextDiskStorageSerializer` | `String` | UTF-8 by default. Text that the encoding can't restore exactly is not written. |
| [Your own](/docs/swift-stash/documentation/custom-serializers/) | Any `Sendable` type | For images, binary formats, and more |

If you change a type so that stored data no longer decodes, the cache treats those entries as missing and deletes their files.

## Choose where the files go

With a directory name, the files go in the caches directory of the app, in `<bundle identifier>-cache/<directory>`. A process without a bundle identifier, such as a command-line tool, uses its process name. The system can purge the caches directory.

To keep entries where the system does not purge them, or in an app group container, pass a directory URL:

```swift
var directory = FileManager.default
    .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("profiles")

let kept = Cache(
    storageEngine: DiskStorageEngine(
        directory: directory,
        keyType: ProfileKey.self,
        serializer: JsonDiskStorageSerializer<Profile>()
    )
)
```

Device backups include Application Support. To leave the cache out, set `isExcludedFromBackup` on its directory after you create the engine:

```swift
var resourceValues = URLResourceValues()
resourceValues.isExcludedFromBackup = true
try directory.setResourceValues(resourceValues)
```

A new directory does not keep this setting. Set it at each launch.

## Use one cache for each directory

Use one live cache for each directory, and share it. A cache does not see what another cache does to its directory. Two caches on one directory can lose each other's new entries, return old values, or bring back removed entries.

Creating an engine stops the process when a live engine for the same directory has another key type, value type, serializer type, or encryption key. Each would delete the files of the other. The engine does not detect two engines with the same settings. It also does not detect two serializers of one type with different settings, such as two text encodings, although those delete or misread each other's entries.

The engine does not coordinate between processes. Do not let an app and its extension use one directory at the same time.

## Set file writing options

Writes are atomic by default. The options that you pass replace the default, so keep `.atomic` among them:

```swift
let protected = DiskStorageEngine(
    directory: "private-profiles",
    keyType: ProfileKey.self,
    serializer: JsonDiskStorageSerializer<Profile>(),
    options: [.atomic, .completeFileProtection]
)
```

Without `.atomic`, an interrupted write can leave part of a value on disk. A serializer for text or bytes would accept it as a whole value. [Writing options](/docs/swift-stash/api/documentation/swiftstash/diskstorageengine/) also explains `.withoutOverwriting`.

## Release memory

A disk cache reads only the entry metadata when you first use it. It reads a value the first time you need it, and keeps it in memory. To release those values, call `unloadValues()`:

```swift
await cache.unloadValues()
```

The entries stay on disk, and the cache reads them again on demand. On Apple platforms, the cache also releases them when the system reports memory pressure.

## When a file fails

A cache call does not throw when storage fails.

| What happens | Result |
| --- | --- |
| Writing an added value fails | The cache keeps the value in memory only, and deletes the older stored value |
| A file is damaged, or its value does not decode | The engine deletes the file |
| A file can't be read for now, such as a protected file on a locked device | The file stays. The entry is missing until you add it again or create a new cache. |
| The directory can't be listed | The cache starts empty, and sees the stored entries only after you create a new cache |

The engine logs write, read, and delete failures. On Apple platforms it uses the unified log, with the subsystem `SwiftStash`, and marks the details that could reveal cache keys or values as private. Elsewhere it writes only the type of the error to standard error.

## Files from earlier releases

The current release reads files that earlier releases wrote, and rewrites them in the current format. Earlier releases can't read the current format. [Entry files](/docs/swift-stash/documentation/limits/#entry-files) describes the format.

## A complete program

<!-- include: Examples/disk-cache/Sources/DiskCacheExample/main.swift -->

To protect the files with your own key, [encrypt the entries](/docs/swift-stash/documentation/encrypting-entries-on-disk/).
