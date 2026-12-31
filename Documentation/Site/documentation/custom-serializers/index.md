---
title: "Write a serializer"
description: "Store your own format on disk by converting values to bytes and back."
group: Guides
order: 8
---

# Write a serializer

`DiskStorageEngine` writes bytes. Write a `DiskStorageSerializer` when `JsonDiskStorageSerializer` and `TextDiskStorageSerializer` do not fit, such as for images or a binary format.

## Convert a value and back

A serializer has two methods, `serialize(_:)` and `deserialize(_:)`. This program stores a temperature as eight bytes, and reads it back from disk.

<!-- include: Examples/custom-serializer/Sources/CustomSerializerExample/main.swift -->

Without an encryption key, the engine writes the bytes of your serializer as they are, after its own entry header.

## Report failures

| Method | How to fail | Result |
| --- | --- | --- |
| `serialize(_:)` | Throw | The value stays in memory only, and the older stored value is deleted |
| `deserialize(_:)` | Throw, or return `nil` | The engine deletes the file, and the read returns `nil` |

Reject a value that you can't restore exactly. Return `nil` for data that is not yours, such as data of the wrong length.

## Keep the serializer off the main actor

The cache calls the serializer on [its own queue](/docs/swift-stash/documentation/actor-isolation/#where-the-work-runs), one call at a time. A serializer therefore can't be isolated to an actor.

Some targets isolate code to the main actor by default, as the app template of Xcode does. There, a serializer that declares the conformance in its type declaration stays nonisolated. The compiler reports an error for a serializer marked `@MainActor`. If you add the conformance in an extension, write `nonisolated extension`.

## One directory, one serializer

Use a new directory when you change the settings of a serializer. The engine can't detect the change. See [use one cache for each directory](/docs/swift-stash/documentation/storing-on-disk/#use-one-cache-for-each-directory).
