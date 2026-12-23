import XCTest
import DeltiqCore

/// Regression guard for the real user bug report: switching a plan's Training Location
/// from Gym to Home Gym (two dumbbells) left all three training days at 0 exercises.
/// Walks the exact exercise list of the shipped "Ganzkörper 3x"/"full_body" template
/// (`ProgramTemplates.fullBody`) and asserts every one resolves to `.stayCompatible` or
/// `.swap` for `.homeGym` — never `.keep`, which is how an exercise silently disappears.
final class HomeGymAlternativesCompatibilityTests: XCTestCase {

    /// Day A/B/C of `ProgramTemplates.fullBody`, in order — kept as a literal list rather
    /// than reading the template directly so this test still catches a regression even if
    /// a future edit to the template's own exercise list introduces one.
    private let fullBodyDays: [[String]] = [
        ["Leg Press", "Bench Press", "Cable Seated Row", "Dumbbell Shoulder Press", "Barbell Curl"],
        ["Romanian Deadlift", "Dumbbell Incline Bench Press", "Cable Pulldown", "Lateral Raise", "Cable Triceps Pushdown"],
        ["Glute Bridge (on Bench)", "Lying Leg Curl", "Dumbbell One-Arm Row", "Hammer Curl", "Skull Crusher"],
    ]

    func testFullBodyTemplateHasNoKeepsForHomeGym() {
        for day in fullBodyDays {
            var taken: Set<String> = []
            for name in day {
                let resolution = ExerciseLibraryData.resolveAlternative(
                    forExerciseName: name, targetEnvironment: .homeGym, excluding: taken)
                switch resolution {
                case .stayCompatible:
                    taken.insert(name)
                case .swap(let spec):
                    XCTAssertTrue(
                        ExerciseLibraryData.isCompatibleWith(exerciseName: spec.name, environment: .homeGym),
                        "\(name) resolved to '\(spec.name)' which is itself incompatible with homeGym")
                    taken.insert(spec.name)
                case .keep:
                    XCTFail("\(name) has no valid homeGym alternative (resolves to .keep) — " +
                        "the shipped 'Ganzkörper 3x' template would lose this exercise on a Gym -> Home Gym switch")
                }
            }
        }
    }

    /// Same walk, but asserts no training day ends up with a duplicate exercise name —
    /// mirrors `PlanEnvironmentMigratorTests.testHomeGymSwapNeverCreatesDuplicateExercisesInADay`
    /// for the real shipped template instead of a synthetic one.
    func testFullBodyTemplateProducesNoDuplicateNamesPerDay() {
        for day in fullBodyDays {
            // Wie PlanEnvironmentMigrator: `taken` startet mit JEDEM Original-
            // Namen des Tages, nicht erst mit den bereits verarbeiteten — sonst
            // koennte ein frueher Ersatz einen Namen treffen, den ein spaeter im
            // Tag folgender Original-Eintrag noch traegt.
            var taken = Set(day)
            var resultingNames: [String] = []
            for name in day {
                switch ExerciseLibraryData.resolveAlternative(forExerciseName: name, targetEnvironment: .homeGym, excluding: taken) {
                case .stayCompatible:
                    resultingNames.append(name)
                    taken.insert(name)
                case .swap(let spec):
                    resultingNames.append(spec.name)
                    taken.insert(spec.name)
                case .keep:
                    resultingNames.append(name)
                }
            }
            XCTAssertEqual(resultingNames.count, Set(resultingNames).count,
                "duplicate exercise in a home-gym day: \(resultingNames)")
        }
    }

    /// The one exercise in the template whose only homeGym blocker is a missing bench
    /// (`homeProfile` has no bench/rack) now has an explicit curated entry instead of
    /// relying only on the generic same-muscle/same-pattern fallback search.
    func testDumbbellOneArmRowHasExplicitCuratedHomeGymAlternative() {
        XCTAssertEqual(ExerciseLibraryData.alternatives["dumbbellRowOneArm"]?[.homeGym], "dumbbellBentOverRow")
    }
}
