import XCTest
@testable import DeltiqCore

/// Die Einheit einer Vorgabe (Sekunden oder Wiederholungen) haengt an der `ExerciseSpec`, nicht allein
/// am Katalognamen. Anlass (Issue #311, Onboarding-Matrix): Burpees sind im Katalog zeitbasiert, mehrere
/// Vorlagen schreiben aber Wiederholungen vor ("12 Burpees" im Auf-Zeit-Tag) - Vorschau und gespeicherter
/// Plan machten daraus "12 Sek.".
final class ExerciseSpecUnitTests: XCTestCase {

    private var aRepBasedCatalogExercise: String {
        ExerciseLibraryData.all.first { !$0.isTimeBased && !$0.isCardio }!.name
    }

    func testWithoutAnExplicitUnitTheCatalogDefaultApplies() {
        XCTAssertTrue(ExerciseSpec(name: "Plank", sets: 3, repsMin: 30, repsMax: 45).isTimeBased)
        XCTAssertTrue(ExerciseSpec(name: "Burpees", sets: 3, repsMin: 20, repsMax: 30).isTimeBased)
        XCTAssertFalse(ExerciseSpec(name: aRepBasedCatalogExercise, sets: 3, repsMin: 8, repsMax: 12).isTimeBased)
        XCTAssertFalse(ExerciseSpec(name: "Ganz Erfundene Testuebung", sets: 3, repsMin: 8, repsMax: 12).isTimeBased)
    }

    func testAnExplicitUnitWinsOverTheCatalogDefaultInBothDirections() {
        XCTAssertFalse(ExerciseSpec(name: "Burpees", sets: 1, repsMin: 15, repsMax: 15, isTimeBased: false).isTimeBased)
        XCTAssertTrue(ExerciseSpec(name: aRepBasedCatalogExercise, sets: 3, repsMin: 30, repsMax: 45, isTimeBased: true).isTimeBased)
    }

    func testTheCatalogDefaultOfBurpeesStaysTimeBased() {
        // Nicht pauschal umstellen: Logging, PR-Erkennung und generierte Plaene (Haltezeit) haengen am Katalog.
        XCTAssertTrue(ExerciseLibraryData.byName["Burpees"]?.isTimeBased ?? false)
    }

    func testCopiesKeepTheExplicitUnit() {
        let spec = ExerciseSpec(name: "Burpees", sets: 1, repsMin: 15, repsMax: 15, isTimeBased: false)
        XCTAssertEqual(spec.withTargetRir(3).explicitIsTimeBased, false)
        XCTAssertFalse(spec.withTargetRir(3).isTimeBased)
    }

    func testTheUnitChangesTheSpecIdentity() {
        let asReps = ExerciseSpec(name: "Burpees", sets: 3, repsMin: 8, repsMax: 12, isTimeBased: false)
        let asDefault = ExerciseSpec(name: "Burpees", sets: 3, repsMin: 8, repsMax: 12)
        XCTAssertNotEqual(asReps, asDefault, "Specs mit verschiedener Einheit sind verschiedene Vorgaben")
    }

    /// Der eigentliche Regressionsschutz: in KEINER Vorlage (auch nicht in den Equipment-Varianten) darf eine
    /// Vorgabe Zahlen tragen, die nicht zu ihrer Einheit passen - sonst steht "12 Sek." Burpees im Plan.
    func testEveryTemplateExerciseCarriesNumbersThatFitItsUnit() {
        var offenders: [String] = []
        for template in ProgramTemplates.all {
            let variantDays = (template.equipmentVariants ?? []).flatMap(\.days)
            for day in template.days + variantDays {
                for spec in day.exercises where !spec.isCardio {
                    if spec.isTimeBased {
                        if spec.repsMin < 10 {
                            offenders.append("\(template.id)/\(day.name): \(spec.name) \(spec.repsMin)-\(spec.repsMax) als Sekunden")
                        }
                    } else if spec.repsMax > 50 {
                        offenders.append("\(template.id)/\(day.name): \(spec.name) \(spec.repsMin)-\(spec.repsMax) als Wiederholungen")
                    }
                }
            }
        }
        XCTAssertTrue(offenders.isEmpty, offenders.joined(separator: "\n"))
    }
}
