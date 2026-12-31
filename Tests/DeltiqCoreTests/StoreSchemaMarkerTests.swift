import XCTest
@testable import DeltiqCore

/// Review OB-06: das Widget oeffnet den Store nur, wenn die App ihn schon mit demselben Datenmodell geoeffnet hat.
final class StoreSchemaMarkerTests: XCTestCase {

    private func makeStoreURL() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir.appendingPathComponent("default.store")
    }

    func testAStoreTheAppNeverRecordedDoesNotMatch() throws {
        XCTAssertFalse(StoreSchemaMarker.matches("model-a", storeAt: try makeStoreURL()))
    }

    func testOnlyTheModelTheAppRecordedLastMatches() throws {
        let store = try makeStoreURL()

        StoreSchemaMarker.record("model-a", forStoreAt: store)
        XCTAssertTrue(StoreSchemaMarker.matches("model-a", storeAt: store))
        XCTAssertFalse(StoreSchemaMarker.matches("model-b", storeAt: store))

        StoreSchemaMarker.record("model-b", forStoreAt: store)
        XCTAssertTrue(StoreSchemaMarker.matches("model-b", storeAt: store))
        XCTAssertFalse(StoreSchemaMarker.matches("model-a", storeAt: store))
    }
}
