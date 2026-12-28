import Foundation
import SwiftStash
import Testing

private struct Temperature: Equatable {
    let celsius: Double
}

/// A serializer written as in an app, without any isolation of its own.
private struct TemperatureSerializer: DiskStorageSerializer {
    func serialize(_ value: Temperature) throws -> Data {
        Data(String(value.celsius).utf8)
    }

    func deserialize(_ data: Data) throws -> Temperature? {
        String(data: data, encoding: .utf8).flatMap(Double.init).map(Temperature.init(celsius:))
    }
}

/// Serializers in a target that isolates code to the main actor by default.
///
/// The cache calls its serializer on its own queue, so the serializer must not be isolated.
struct MainActorSerializerTests {

    @Test func `values survive unloading and reloading`() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let temperature = Temperature(celsius: 21.5)
        let cache = Cache(storageEngine: DiskStorageEngine(directory: directory, keyType: String.self, serializer: TemperatureSerializer()))
        await cache.add(temperature, for: "office")

        await cache.unloadValues()
        #expect(await cache["office"] == temperature)

        let reloaded = Cache(storageEngine: DiskStorageEngine(directory: directory, keyType: String.self, serializer: TemperatureSerializer()))
        #expect(await reloaded["office"] == temperature)
    }

    /// Compiles only when the serializer isn't isolated to the main actor.
    @Test nonisolated func `serializers can be used outside the main actor`() throws {
        let serializer = TemperatureSerializer()
        let data = try serializer.serialize(Temperature(celsius: 21.5))
        #expect(data == Data("21.5".utf8))
    }
}
