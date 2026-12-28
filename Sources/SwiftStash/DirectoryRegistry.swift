import Foundation

/// What decides which entry files a disk storage engine can read
struct DiskStorageConfiguration: Hashable {
    let keyType: ObjectIdentifier
    let valueType: ObjectIdentifier
    let serializerType: ObjectIdentifier

    /// The entry file name of an empty cache key, which differs between encryption keys and without one
    let fileNameProbe: String
}

/// The directories used by live disk storage engines, and the configuration of the engines using each.
///
/// An engine deletes the entry files it can't read, so two engines with different configurations
/// in one directory would delete each other's entries. A directory should have only one live
/// cache, but the registry doesn't enforce that for engines with the same configuration (see ADR-0004).
final class DirectoryRegistry: @unchecked Sendable {
    // Unchecked: `claims` is only accessed while holding `lock`.

    static let shared = DirectoryRegistry()

    private let lock = NSLock()
    private var claims: [String: (configuration: DiskStorageConfiguration, count: Int)] = [:]

    /// Records that an engine with a configuration uses a directory.
    ///
    /// - Returns: `false`, without recording anything, when a live engine with another configuration uses the directory.
    func claim(_ path: String, for configuration: DiskStorageConfiguration) -> Bool {
        lock.withLock {
            guard let claim = claims[path] else {
                claims[path] = (configuration, 1)
                return true
            }
            guard claim.configuration == configuration else {
                return false
            }
            claims[path] = (configuration, claim.count + 1)
            return true
        }
    }

    /// Records that an engine no longer uses a directory it claimed.
    func release(_ path: String) {
        lock.withLock {
            guard let claim = claims[path] else {
                return
            }
            claims[path] = claim.count > 1 ? (claim.configuration, claim.count - 1) : nil
        }
    }
}
