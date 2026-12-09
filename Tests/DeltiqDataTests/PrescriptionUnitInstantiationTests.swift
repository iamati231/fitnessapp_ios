#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Issue #311 (Onboarding-Matrix): die Einheit einer Vorgabe (Sekunden oder Wiederholungen) steht an der
/// `ExerciseSpec`, nicht allein am Katalognamen. Burpees sind im Katalog zeitbasiert, mehrere Vorlagen
/// schreiben aber Wiederholungen vor - `ProgramInstantiator` machte daraus gespeicherte "Sekunden".
/// Diese Tests beweisen, dass Vorschau (`ExerciseSpec.isTimeBased`) und gespeicherter Plan
/// (`Exercise.isTimeBased`) dieselbe Einheit tragen, ohne den Katalog-Standard pauschal umzustellen.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class PrescriptionUnitInstantiationTests: XCTestCase {

    private var container: ModelContainer!

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
    }

    override func tearDown() {
        container = nil
    }

    func testMakeExerciseUsesTheExplicitUnitAndFallsBackToTheCatalog() {
        let names = ProgramInstantiator.libraryLookupNames()
        let specs = ProgramInstantiator.libraryLookupSpecs()
        func make(_ spec: ExerciseSpec) -> Exercise {
            ProgramInstantiator.makeExercise(
                from: spec, orderIndex: 0, timeBasedNames: names.timeBased,
                compoundNames: names.compound, librarySpecByName: specs, day: nil
            )
        }
        XCTAssertFalse(make(ExerciseSpec(name: "Burpees", sets: 1, repsMin: 15, repsMax: 15, isTimeBased: false)).isTimeBased,
                       "explizit Wiederholungen")
        XCTAssertTrue(make(ExerciseSpec(name: "Burpees", sets: 3, repsMin: 20, repsMax: 30)).isTimeBased,
                      "ohne explizite Einheit gilt der Katalog-Standard (zeitbasiert)")
        XCTAssertTrue(make(ExerciseSpec(name: "Plank", sets: 3, repsMin: 30, repsMax: 45)).isTimeBased)
    }

    func testInstantiatedBurpeesCarryTheUnitOfTheirTemplatePrescription() {
        let context = container.mainContext
        let templatesWithBurpees = ProgramTemplates.all.filter { template in
            template.days.contains { $0.exercises.contains { $0.name == "Burpees" } }
        }
        XCTAssertFalse(templatesWithBurpees.isEmpty)

        for template in templatesWithBurpees {
            let expected = template.days.flatMap(\.exercises).filter { $0.name == "Burpees" }
            let plan = ProgramInstantiator.instantiate(template, in: context)
            let saved = plan.days.flatMap(\.exercises).filter { $0.name == "Burpees" }
            XCTAssertEqual(saved.count, expected.count, "\(template.id): Burpees-Anzahl")
            for exercise in saved {
                XCTAssertFalse(exercise.isTimeBased,
                               "\(template.id): Burpees mit \(exercise.repsMin)-\(exercise.repsMax) sind Wiederholungen, nicht Sekunden")
                XCTAssertTrue(expected.contains { $0.repsMin == exercise.repsMin && $0.repsMax == exercise.repsMax },
                              "\(template.id): gespeicherte Zahlen \(exercise.repsMin)-\(exercise.repsMax) entsprechen der Vorlage")
            }
        }
    }

    func testOtherTimeBasedExercisesOfTheSamePlanKeepTheirCatalogUnit() throws {
        // Nicht pauschal: im selben Plan bleibt Plank zeitbasiert, waehrend die Burpees Wiederholungen sind.
        let template = try XCTUnwrap(ProgramTemplates.all.first { $0.id == "bodyweight_mastery" })
        let plan = ProgramInstantiator.instantiate(template, in: container.mainContext)
        let exercises = plan.days.flatMap(\.exercises)
        let plank = try XCTUnwrap(exercises.first { $0.name == "Plank" })
        let burpees = try XCTUnwrap(exercises.first { $0.name == "Burpees" })
        XCTAssertTrue(plank.isTimeBased)
        XCTAssertFalse(burpees.isTimeBased)
        XCTAssertEqual(burpees.repsMin, 8)
        XCTAssertEqual(burpees.repsMax, 12)
    }
}
#endif
