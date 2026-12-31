import XCTest

/// Audit 2026-12, Befunde „Hoch“ rund um Sicherung, Import und Zurücksetzen.
/// Die betroffenen Stellen sind private SwiftUI-/SwiftData-Methoden, deshalb
/// Quelltext-Prüfung. Das Verhalten selbst prüft `DataImportSafetyTests` (nur
/// auf macOS/iOS lauffähig).
final class BackupImportSafetyTests: XCTestCase {

    private func source(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // this file
            .deletingLastPathComponent() // DeltiqUITests
            .deletingLastPathComponent() // Tests
            .appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
            .replacingOccurrences(of: "\r\n", with: "\n")
    }

    private func slice(_ text: String, from start: String, to end: String) throws -> String {
        let lower = try XCTUnwrap(text.range(of: start), "\(start) nicht gefunden")
        let upper = try XCTUnwrap(
            text.range(of: end, range: lower.upperBound..<text.endIndex), "\(end) nicht gefunden")
        return String(text[lower.lowerBound..<upper.lowerBound])
    }

    private var importService: String {
        get throws { try source("Sources/DeltiqData/Export/DataImportService.swift") }
    }

    // MARK: S3-04

    func testReplaceImportStopsWhenTheSafetyBackupFails() throws {
        let view = try source("Sources/DeltiqUI/Settings/DataImportView.swift")
        let run = try slice(view, from: "private func runImport() {", to: "rescheduleImportedReminders()")
        XCTAssertFalse(run.contains("try? await BackupService.createBackupAsync"),
                       "ein Fehlschlag der Sicherung darf nicht verschluckt werden")
        let backupCatch = try slice(run, from: "reason: .preImport)", to: "performImport(")
        XCTAssertTrue(backupCatch.contains("if strategy == .replace"))
        XCTAssertTrue(backupCatch.contains("return"), "bei Ersetzen ohne Sicherung abbrechen")
    }

    // MARK: S3-05

    func testFailedImportIsRolledBackAfterSavingEarlierChanges() throws {
        let run = try slice(try importService, from: "private static func runImport(",
                            to: "private static func mergeImport(")
        let preSave = try XCTUnwrap(run.range(of: "try context.save()"))
        let merge = try XCTUnwrap(run.range(of: "try await mergeImport("))
        let rollback = try XCTUnwrap(run.range(of: "context.rollback()"))
        XCTAssertTrue(preSave.upperBound < merge.lowerBound,
                      "erst offene Änderungen sichern, sonst verwirft der Rollback sie")
        XCTAssertTrue(merge.upperBound < rollback.lowerBound)
    }

    // MARK: S3-06

    func testOnlyOneImportRunsAtATime() throws {
        let run = try slice(try importService, from: "private static func runImport(",
                            to: "private static func mergeImport(")
        let guardLine = try XCTUnwrap(run.range(of: "guard !isImporting else { throw ImportError.alreadyRunning }"))
        let autosave = try XCTUnwrap(run.range(of: "context.autosaveEnabled = false"))
        let rollback = try XCTUnwrap(run.range(of: "context.rollback()"))
        XCTAssertTrue(guardLine.upperBound < autosave.lowerBound && guardLine.upperBound < rollback.lowerBound,
                      "ein abgewiesener zweiter Lauf darf den ersten nicht anfassen")
        XCTAssertTrue(run.contains("defer { isImporting = false }"))
    }

    func testBackupListLocksWhileItWorks() throws {
        let view = try source("Sources/DeltiqUI/Settings/BackupListView.swift")
        XCTAssertTrue(view.contains("onBack: operation == .idle ? { dismiss() } : nil"))
        XCTAssertTrue(view.contains(".deltiqSwipeBackEnabled(operation == .idle)"))
        let menu = try slice(view, from: "Menu {", to: ".accessibilityLabel(")
        XCTAssertTrue(menu.contains(".disabled(operation != .idle)"))
    }

    func testImportScreenCannotBeLeftWhileImporting() throws {
        let view = try source("Sources/DeltiqUI/Settings/DataImportView.swift")
        XCTAssertTrue(view.contains("onBack: isImporting ? nil : { dismiss() }"))
        XCTAssertTrue(view.contains(".deltiqSwipeBackEnabled(!isImporting)"))
    }

    // MARK: S8-05

    /// Jede optionale Profilspalte wird nur übernommen, wenn die Datei sie hat.
    func testProfileImportOnlyAppliesPresentColumns() throws {
        let body = try slice(try importService, from: "private static func importProfile(",
                             to: "private static func restoreNutritionFilters(")
        let required: Set<String> = ["birthDate", "heightCm", "profile", "environment"]
        let assignment = try NSRegularExpression(pattern: #"\bp\.(\w+) = "#)
        let column = try NSRegularExpression(pattern: #"row(?:\[|\.\w+\()"(\w+)""#)
        var guarded = 0
        for line in body.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            let range = NSRange(line.startIndex..., in: line)
            guard let match = assignment.firstMatch(in: line, range: range),
                  let field = Range(match.range(at: 1), in: line) else { continue }
            if required.contains(String(line[field])) { continue }
            guard line.hasPrefix(#"apply(""#) else {
                XCTFail("ungeschützt: \(line)")
                continue
            }
            guarded += 1
            let applied = line.dropFirst(7).prefix(while: { $0 != "\"" })
            for found in column.matches(in: line, range: range) {
                let name = try XCTUnwrap(Range(found.range(at: 1), in: line))
                XCTAssertEqual(String(line[name]), String(applied), "Spaltenname passt nicht: \(line)")
            }
        }
        XCTAssertGreaterThan(guarded, 35, "der Test muss die Profilfelder wirklich erfassen")
    }

    // MARK: S2-03

    func testTrophyRoomToleratesDuplicateTemplateIDs() throws {
        let view = try source("Sources/DeltiqUI/History/PRHistoryView.swift")
        XCTAssertFalse(view.contains("Dictionary(uniqueKeysWithValues: allTemplates"))
    }

    // MARK: ES-10

    /// Ein ersetzter oder geloeschter Bestand hat kein laufendes Training mehr:
    /// Pausen-Timer und geplante "Pause vorbei"-Mitteilung muessen weg.
    func testEveryDataReplacementEndsTheRestTimer() throws {
        for (file, start) in [
            ("Sources/DeltiqUI/Settings/DataImportView.swift", "private func runImport() {"),
            ("Sources/DeltiqUI/Settings/BackupListView.swift", "private func restore("),
            ("Sources/DeltiqUI/Settings/SettingsView.swift", "private func resetApp("),
        ] {
            let body = try slice(try source(file), from: start, to: "\n    }\n")
            XCTAssertTrue(body.contains("restTimerActivity.endRestTimer(reason: .skipped)"), file)
            XCTAssertTrue(body.contains("ReminderScheduler.cancelRestTimerEnd()"), file)
        }
    }

    // MARK: ES-11 / OB-07

    func testWidgetsReloadAfterDataChanges() throws {
        for (file, start) in [
            ("Sources/DeltiqUI/Settings/DataImportView.swift", "private func runImport() {"),
            ("Sources/DeltiqUI/Settings/BackupListView.swift", "private func restore("),
            ("Sources/DeltiqUI/Settings/SettingsView.swift", "private func resetApp("),
        ] {
            let body = try slice(try source(file), from: start, to: "\n    }\n")
            XCTAssertTrue(body.contains("HomeWidgets.reload()"), file)
        }
        // Beim App-Start und beim Verlassen der App: Messung, Profil und alles Weitere.
        let root = try source("Sources/DeltiqUI/RootView.swift")
        let phaseChange = try slice(root, from: ".onChange(of: scenePhase)", to: ".task {")
        XCTAssertTrue(phaseChange.contains("if phase == .background { HomeWidgets.reload() }"))
        let launch = try slice(root, from: ".task {", to: "\n    }\n")
        XCTAssertTrue(launch.contains("HomeWidgets.reload()"))
    }

    // MARK: S3-07

    func testResetCanAlsoDeleteBackupsAndExports() throws {
        let view = try source("Sources/DeltiqUI/Settings/SettingsView.swift")
        XCTAssertTrue(view.contains("Task { await resetApp(removingFiles: false) }"))
        XCTAssertTrue(view.contains("Task { await resetApp(removingFiles: true) }"))
        let reset = try slice(view, from: "private func resetApp(removingFiles: Bool) async {",
                              to: "isResetting = true")
        XCTAssertTrue(reset.contains("UserFileWipe.remove("))
        XCTAssertTrue(reset.contains("reason: .preReset"), "ohne „alles löschen“ bleibt die Vorab-Sicherung")
    }

    /// Jeder Knopf muss die Variante auslösen, die sein Text verspricht.
    func testEachResetButtonMatchesItsLabel() throws {
        let view = try source("Sources/DeltiqUI/Settings/SettingsView.swift")
            .split(whereSeparator: \.isWhitespace).joined(separator: " ")
        for (flag, key) in [("false", "action"), ("true", "actionWithFiles")] {
            XCTAssertTrue(view.contains(
                "Task { await resetApp(removingFiles: \(flag)) } } label: { "
                    + "Text(\"settings.confirm.reset.\(key)\", bundle: .module)"), key)
        }
    }

    /// Nur „auch Sicherungen“ löscht Dateien, die alte Datenbank nur, wenn die
    /// App sie nicht selbst benutzt, und bei nicht öffnendem Gruppen-Speicher gar
    /// nichts: das träfe die Sicherungen, aber nicht die aktuellen Daten.
    func testOnlyTheWithFilesResetDeletesFilesAndOnlyOnAHealthyStore() throws {
        let view = try source("Sources/DeltiqUI/Settings/SettingsView.swift")
        let body = try slice(view, from: "private func resetApp(removingFiles: Bool) async {",
                             to: "isResetting = true")
        let branches = body.components(separatedBy: "} else {")
        XCTAssertEqual(branches.count, 2)
        let withFiles = try XCTUnwrap(branches.first)
        let guardStart = try XCTUnwrap(
            withFiles.range(of: "if case .fellBackAfterGroupStoreFailure = SharedStore.health {"),
            "Speicher-Schutz fehlt")
        let wipe = try XCTUnwrap(withFiles.range(of: "UserFileWipe.remove("))
        XCTAssertTrue(guardStart.upperBound < wipe.lowerBound)
        XCTAssertTrue(withFiles[guardStart.upperBound..<wipe.lowerBound].contains("return"))
        XCTAssertTrue(withFiles.contains("removingOldStore: SharedStore.health == .ok"))
        XCTAssertFalse(branches.last?.contains("UserFileWipe") ?? true)
    }

    /// Die Löschliste muss die Ordner treffen, in die die App wirklich schreibt.
    func testWipedNamesMatchTheWritingCode() throws {
        for (file, name) in [
            ("Sources/DeltiqData/Export/BackupService.swift", "\"Backups\""),
            ("Sources/DeltiqUI/Settings/DataExportView.swift", "\"exports\""),
            ("Sources/DeltiqUI/Settings/DataImportView.swift", "\"imports\""),
            ("Sources/DeltiqUI/Settings/DataImportView.swift", "\"import-errors.csv\""),
            ("Sources/DeltiqUI/Progress/StrengthProgressDiagnostics.swift", "\"strength_p0_diag.json\""),
            ("Sources/DeltiqActivities/TimedWorkoutBackgroundDiagnostics.swift", "\"timed_workout_bg_p0_diag.json\""),
            ("Sources/DeltiqData/SharedStore.swift", "\"default.store\""),
        ] {
            XCTAssertTrue(try source(file).contains(name), "\(name) fehlt in \(file)")
            XCTAssertTrue(try source("Sources/DeltiqCore/DataPortability/UserFileWipe.swift").contains(name),
                          "\(name) fehlt in der Löschliste")
        }
    }
}
