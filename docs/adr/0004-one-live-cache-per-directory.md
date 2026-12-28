# One live cache per storage directory

A storage directory belongs to one live cache at a time. A cache acts on the entry metadata it loaded when it was first used, and never checks whether another cache has changed the entry files since. When two caches use one directory, an ordinary read in one can write an outdated entry header over the other's newer value, bring back an entry the other removed, or delete an entry the other just added. Without atomic writes, one can also delete a file the other is still writing.

Earlier releases documented that disk storage engines with the same configuration could share a directory. We rule that out in the documentation rather than support it, and don't enforce the rule between engines with the same configuration.

## Considered Options

- **Supporting shared directories**: rejected because every entry header update and every deletion would first have to check the file on disk, and two caches would still disagree about counts, costs, and eviction order. Apps that need a cache in several places can share the `Cache` itself, which is an actor.
- **Stopping the process when a second engine with the same configuration uses a directory**: rejected because it would crash apps that share a directory today, mostly without visible harm, and apps that briefly keep an old cache alive while they create its replacement.

## Consequences

- The disk storage engine still stops the process when a live engine with another key type, value type, serializer type, or encryption key uses the directory, since each engine would delete all of the other's entry files as unreadable.
- Nothing detects two caches with the same configuration in one directory. Their entries can be lost, outdated, or come back after being removed.
- Engines whose serializers have the same type but different settings, such as two text encodings, aren't detected either, and delete or misread each other's entries.
- The engine doesn't coordinate with other processes, so an app and its extensions can't use one directory at the same time either.
