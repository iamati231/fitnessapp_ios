#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData

/// Review DA-04 und DA-08: wann der automatische Lauf eine Sicherung anlegt.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class AutomaticBackupTests: XCTestCase {

    /// Fuehrt den Lauf gegen einen leeren Sicherungsordner und frische Defaults aus.
    private func runAutomaticBackup(
        preparing: (ModelContext) -> Void
    ) throws -> BackupService.Generation? {
        let container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        preparing(container.mainContext)
        try container.mainContext.save()

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AutomaticBackupTests-\(UUID().uuidString)", isDirectory: true)
        let suite = "AutomaticBackupTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let originalDirectory = BackupService.backupsDirectoryOverride
        let originalHealth = SharedStore.health
        BackupService.backupsDirectoryOverride = directory
        SharedStore.health = .ok
        defer {
            BackupService.backupsDirectoryOverride = originalDirectory
            SharedStore.health = originalHealth
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        return BackupService.runAutomaticBackupIfDue(context: container.mainContext, defaults: defaults)
    }

    func testDataWithoutAnyWorkoutIsBackedUp() throws {
        let generation = try runAutomaticBackup { $0.insert(WaterEntry(amountMl: 500)) }

        XCTAssertEqual(generation?.reason, .automatic)
    }

    func testAnEmptyStoreIsNotBackedUp() throws {
        let generation = try runAutomaticBackup { _ in }

        XCTAssertNil(generation)
    }

    func testNothingIsBackedUpWhileAnImportRuns() throws {
        DataImportService.isImporting = true
        defer { DataImportService.isImporting = false }

        let generation = try runAutomaticBackup { $0.insert(WaterEntry(amountMl: 500)) }

        XCTAssertNil(generation)
    }
}
#endif
