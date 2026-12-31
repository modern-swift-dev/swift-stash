---
title: "Defaults and limits"
description: "Default values, the mistakes that stop the process, and the format of entry files."
group: Reference
order: 1
---

# Defaults and limits

## Defaults

| Setting | Default |
| --- | --- |
| Eviction policy | `.lru(threshold: 300)` |
| Clock | `SystemClock` |
| `maxCount`, `costLimit` | No limit |
| Disk writing options | `[.atomic]` |
| Encryption key | None |
| Encoding of `TextDiskStorageSerializer` | UTF-8 |

## Mistakes that stop the process

These are programming errors. They stop the process in debug and release builds.

| Mistake | When |
| --- | --- |
| An eviction threshold that is not a number | Creating a cache |
| An entry lifetime that is not a number | `add` or `value(for:expiresAfter:orFetch:)` |
| An encryption key shorter than 256 bits | Creating a disk storage engine |
| The writing options `.atomic` and `.withoutOverwriting` together | Creating a disk storage engine |
| A live engine on the same directory with another key type, value type, serializer type, or encryption key | Creating a disk storage engine |
| An engine that returns metadata and does not implement `loadValue(for:)` | The first time the cache needs a value |

## Time limits

| Limit | Value |
| --- | --- |
| Device date moving back without removing entries | Up to 60 seconds |
| Time between two stored accesses of one LRU entry | 1% of the threshold, at most 60 seconds |

## Entry files

A disk storage engine writes one file for each entry, with the extension `cache_entry`.

- **Name:** a SHA-256 hash of the cache key, so the length of the cache key does not matter. With an encryption key, an HMAC-SHA256.
- **Content:** a short entry header with the entry metadata, then the bytes of your serializer. With an encryption key, both are encrypted.

Updating an access date normally writes only the entry header. `clear()` removes entry files and the temporary files of interrupted writes. It leaves other files in the directory.
