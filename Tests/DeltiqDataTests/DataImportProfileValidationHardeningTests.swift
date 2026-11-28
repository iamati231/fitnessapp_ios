import XCTest

/// Audit-Fund (Modul Export/Import/Backup): `importProfile` uebernahm
/// `height_cm`/`goal_weight_kg` ungeprueft und liess einen ungueltigen
/// `profile`/`environment`-Rohwert still auf `.male`/`.gym` zurueckfallen;
/// `importPlans`/`importCustomExercises` zeigten dasselbe Muster fuer
/// `target_environment`/`difficulty_level`/`recovery_class`, obwohl
/// strukturell identische Enum-Spalten in denselben Funktionen (Gear `type`,
/// ExerciseTemplate `equipment`/`primary_muscle`) bereits korrekt als Fehler
/// behandelt wurden. `runImport`/die betroffenen Importer sind `private
/// static` ohne DI-Seam (siehe `DataImportSettingsAtomicityTests`) - daher
/// Quelltext-Pruefung statt eines Ende-zu-Ende-Imports.
final class DataImportProfileValidationHardeningTests: XCTestCase {
    private var source: String {
        get throws {
            let url = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/DeltiqData/Export/DataImportService.swift")
            return try String(contentsOf: url, encoding: .utf8)
        }
    }

    func testImportProfileRejectsImplausibleHeight() throws {
        XCTAssertTrue(try source.contains("guard (100...250).contains(height) else {"),
                      "height_cm must be range-checked (100...250 cm) before being stored, matching Onboarding/BodyDataEditorView")
    }

    func testImportProfileNoLongerDefaultsInvalidEnumsSilently() throws {
        let text = try source
        XCTAssertFalse(text.contains("BodyFormulaProfile(rawValue: row[\"profile\"]) ?? .male"),
                       "an invalid profile raw value must be rejected, not silently defaulted to .male")
        XCTAssertFalse(text.contains("EnvironmentType(rawValue: row[\"environment\"]) ?? .gym"),
                       "an invalid environment raw value must be rejected, not silently defaulted to .gym")
        XCTAssertTrue(text.contains("let profileEnum = BodyFormulaProfile(rawValue: row[\"profile\"]),"),
                      "profile must now be a required guard binding")
    }

    func testImportProfileDropsImplausibleGoalWeightInsteadOfStoringIt() throws {
        XCTAssertTrue(try source.contains("row.double(\"goal_weight_kg\").flatMap { $0.isFinite && $0 > 0"),
                      "goal_weight_kg must be dropped (treated as unset) when non-positive or non-finite")
    }

    func testImportPlansRejectsInvalidTargetEnvironment() throws {
        XCTAssertFalse(try source.contains("EnvironmentType(rawValue: row[\"target_environment\"]) ?? .gym"),
                       "an invalid target_environment raw value must be rejected, not silently defaulted to .gym")
    }

    func testImportCustomExercisesRejectsInvalidDifficultyAndRecovery() throws {
        let text = try source
        XCTAssertFalse(text.contains("DifficultyLevel(rawValue: row[\"difficulty_level\"]) ?? .intermediate"),
                       "an invalid difficulty_level raw value must be rejected, not silently defaulted to .intermediate")
        XCTAssertTrue(text.contains("guard let difficulty = DifficultyLevel(rawValue: row[\"difficulty_level\"]),\n                  let recovery = ExerciseRecoveryClass(rawValue: row[\"recovery_class\"]) else {"),
                      "difficulty_level/recovery_class must now be required guard bindings in importCustomExercises")
    }
}
