#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Issue #311 (Onboarding-Matrix, CI-Lauf 48316809382): die Baseline-Substitution gab zwei
/// gesperrten Uebungen derselben Muskelgruppe dieselbe "erste passende" Ersatzuebung - der
/// Tag trug sie danach doppelt. `ProgramInstantiator.instantiate(baselineBands:)` ist der
/// zweite Aufrufer von `ExerciseAlternativeFinder.baselineSubstitute` (neben
/// `ResolvedPlanSelection.withBaselineSubstitution`, dort in `ExerciseAlternativeFinderTests`).
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class BaselineSubstitutionInstantiationTests: XCTestCase {

    func testInstantiatingATemplateWithBaselineBandsNeverDuplicatesAnExerciseInADay() throws {
        let container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let context = container.mainContext

        for band in [BaselineBand.veryLow, .low, .moderate] {
            let bands = BaselineBands(push: band, legs: band, pull: band, core: band, cardio: band)
            for template in ProgramTemplates.all {
                let plan = ProgramInstantiator.instantiate(template, in: context, baselineBands: bands)
                // Gewollte Wiederholungen (Aufwaerm-/Ausklang-Eintraege, L/R-Paare in Zeitformat-Tagen)
                // zaehlen nicht - dieselbe Regel wie im `PlanQualityAnalyzer`.
                for day in plan.days where day.type != .rest && day.timeFormat == nil {
                    let names = day.activeExercises.filter { $0.role == .workingSet }.map(\.name)
                    XCTAssertEqual(Set(names).count, names.count,
                                   "\(template.id)/\(day.name)/\(band): Uebung doppelt in \(names)")
                }
            }
        }
    }

    /// Review PR #317: ein Zeitformat-Tag mit gleichnamigem Paar (kettlebell_advanced "Heavy Pull: EMOM
    /// Snatch": Snatch zweimal) behaelt beide Seiten mit demselben Ersatz - oder verliert beide, wenn es
    /// keinen Ersatz gibt, aber nie nur eine.
    func testInstantiatingKeepsTheSameNamePairOfATimedDayTogether() throws {
        let container = try ModelContainer(
            for: Schema(AppSchema.types),
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let template = try XCTUnwrap(ProgramTemplates.all.first { $0.id == "kettlebell_advanced" })
        for band in [BaselineBand.veryLow, .low, .moderate] {
            let bands = BaselineBands(push: band, legs: band, pull: band, core: band, cardio: band)
            let plan = ProgramInstantiator.instantiate(template, in: container.mainContext, baselineBands: bands)
            let day = try XCTUnwrap(plan.days.first { $0.name == "Heavy Pull: EMOM Snatch" })
            let names = day.activeExercises.map(\.name)
            XCTAssertTrue(names.isEmpty || (names.count == 2 && Set(names).count == 1),
                          "\(band): das Paar bleibt zusammen oder faellt zusammen - war: \(names)")
        }
    }
}
#endif
