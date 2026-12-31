import XCTest

/// Modul-6-Audit: `BackupListView.restore()` rief `BackupService.createBackupAsync(
/// reason: .preImport)` bisher VOR dem Lesen der Ziel-Generation auf.
/// `createBackupAsync` rotiert intern auf `BackupService.maxGenerations` (siehe
/// `BackupServiceFailurePathTests.testStoringANewGenerationAtRotationLimitDeletesTheOldestFile`,
/// das den Mechanismus direkt an `BackupService` belegt) — bei Rotation am
/// Limit UND Restore der aeltesten Generation loeschte die frisch angelegte
/// `preImport`-Sicherung die Ziel-Datei, BEVOR `Data(contentsOf:)` sie lesen
/// konnte. `restore()` ist eine `private` SwiftUI-Methode ohne Test-Seam fuer
/// einen echten Restore-Durchlauf, daher Quelltext-Pruefung der Reihenfolge
/// (gleiches Muster wie `GearEditorPersistenceTests`/`BodyDataEditorRollbackTests`).
final class BackupRestoreOrderTests: XCTestCase {
    private var source: String {
        get throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent() // this file
                .deletingLastPathComponent() // DeltiqUITests
                .deletingLastPathComponent() // Tests
                .appendingPathComponent("Sources/DeltiqUI/Settings/BackupListView.swift")
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    func testRestoreReadsTheTargetGenerationBeforeCreatingThePreImportBackup() throws {
        let source = try source
        guard let restoreStart = source.range(of: "private func restore(_ generation: BackupService.Generation) {") else {
            return XCTFail("restore(_:) not found at the expected signature")
        }
        guard let readLine = source.range(
            of: "let data = try await Task.detached { try Data(contentsOf: generation.url) }.value",
            range: restoreStart.upperBound..<source.endIndex
        ) else {
            return XCTFail("the target-generation read line was not found inside restore(_:)")
        }
        guard let preImportLine = source.range(
            of: "try await BackupService.createBackupAsync(context: ctx, reason: .preImport)",
            range: restoreStart.upperBound..<source.endIndex
        ) else {
            return XCTFail("the preImport backup line was not found inside restore(_:)")
        }

        XCTAssertTrue(
            readLine.upperBound <= preImportLine.lowerBound,
            "restore() must read the target generation's bytes BEFORE creating the preImport safety backup - "
                + "otherwise that backup's own rotation can delete the very file being restored "
                + "(reproducible at BackupService.maxGenerations)"
        )
    }

    func testRestoreReloadsTheListAfterAFailure() throws {
        let source = try source
        guard let restoreStart = source.range(of: "private func restore(_ generation: BackupService.Generation) {") else {
            return XCTFail("restore(_:) not found at the expected signature")
        }
        guard let catchStart = source.range(of: "} catch {", range: restoreStart.upperBound..<source.endIndex) else {
            return XCTFail("restore()'s catch block was not found")
        }
        guard let catchEnd = source.range(of: "\n            }", range: catchStart.upperBound..<source.endIndex) else {
            return XCTFail("restore()'s catch block end was not found")
        }
        let catchBody = source[catchStart.upperBound..<catchEnd.lowerBound]
        XCTAssertTrue(
            catchBody.contains("self.reload()"),
            "a failed restore must reload the generation list, otherwise it can keep showing an " +
                "already-rotated-away generation and a retry repeats the same failure"
        )
    }

    /// Review ES-06: abgelehnte Zeilen wurden beim Wiederherstellen verschwiegen.
    func testRestoreReportsRejectedRows() throws {
        let source = try source
        guard let restoreStart = source.range(of: "private func restore(_ generation: BackupService.Generation) {"),
              let catchStart = source.range(of: "} catch {", range: restoreStart.upperBound..<source.endIndex)
        else {
            return XCTFail("restore(_:) not found")
        }
        let success = source[restoreStart.upperBound..<catchStart.lowerBound]
        XCTAssertTrue(success.contains("result.errorRows"))
        XCTAssertTrue(success.contains("result.errorsCSV"))
    }

    /// Audit-Fund: derselbe Fall wie `SettingsViewResetSaveErrorHandlingTests`
    /// (Settings-Epic Phase 5, Teil 6) fuer `SettingsView.resetApp()` - eine
    /// laufende Pause-Activity ueberlebte dort frueher den Reset, bis
    /// `restTimerActivity.endRestTimer(reason: .skipped)` neben
    /// `TimedWorkoutBackground.shared.endAll()` ergaenzt wurde. Derselbe Fix
    /// fehlte bisher in `restore()`.
    func testRestoreEndsTheRestTimerActivityAfterAReplaceImport() throws {
        let source = try source
        guard let restoreStart = source.range(of: "private func restore(_ generation: BackupService.Generation) {") else {
            return XCTFail("restore(_:) not found at the expected signature")
        }
        guard let endAllLine = source.range(
            of: "TimedWorkoutBackground.shared.endAll()",
            range: restoreStart.upperBound..<source.endIndex
        ) else {
            return XCTFail("the TimedWorkoutBackground.shared.endAll() line was not found inside restore(_:)")
        }
        guard let resultMessageLine = source.range(
            of: "self.resultMessage = String(",
            range: endAllLine.upperBound..<source.endIndex
        ) else {
            return XCTFail("the resultMessage assignment was not found after endAll() inside restore(_:)")
        }
        let cleanupBlock = source[endAllLine.upperBound..<resultMessageLine.lowerBound]

        XCTAssertTrue(
            cleanupBlock.contains("restTimerActivity.endRestTimer(reason: .skipped)"),
            "restore() must end the rest-timer Live Activity, same as SettingsView.resetApp() does - "
                + "otherwise a running pause Activity survives a Replace-Import restore"
        )
    }
}
