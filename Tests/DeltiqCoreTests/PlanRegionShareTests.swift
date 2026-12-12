import XCTest
@testable import DeltiqCore

final class PlanRegionShareTests: XCTestCase {

    // MARK: - Hilfsfunktionen

    private func day(_ exercises: [ExerciseSpec]) -> DaySpec {
        DaySpec(name: "Test", type: .fullBody, sequenceIndex: 1, exercises: exercises)
    }

    private func working(_ name: String, sets: Int) -> ExerciseSpec {
        ExerciseSpec(name: name, sets: sets, repsMin: 8, repsMax: 12, restSeconds: 90, targetRir: 2)
    }

    // MARK: - MuscleRegion-Zuordnung

    func test_muscleRegion_lower() {
        XCTAssertEqual(MuscleRegion(.quads), .lower)
        XCTAssertEqual(MuscleRegion(.hamstrings), .lower)
        XCTAssertEqual(MuscleRegion(.glutes), .lower)
        XCTAssertEqual(MuscleRegion(.calves), .lower)
    }

    func test_muscleRegion_upper() {
        XCTAssertEqual(MuscleRegion(.chest), .upper)
        XCTAssertEqual(MuscleRegion(.back), .upper)
        XCTAssertEqual(MuscleRegion(.shoulders), .upper)
        XCTAssertEqual(MuscleRegion(.biceps), .upper)
        XCTAssertEqual(MuscleRegion(.triceps), .upper)
    }

    func test_muscleRegion_neutral() {
        XCTAssertEqual(MuscleRegion(.core), .neutral)
    }

    // MARK: - Leerer Plan

    func test_emptyPlan_allSharesZero() {
        let share = PlanRegionShare(days: [])
        XCTAssertEqual(share.totalDirectSets, 0)
        XCTAssertEqual(share.share(of: .lower), 0.0)
        XCTAssertEqual(share.share(of: .upper), 0.0)
        XCTAssertEqual(share.share(of: .neutral), 0.0)
    }

    // MARK: - Direktsaetze je Region

    // Bench Press = chest (upper), Back Squat = quads (lower), Lying Leg Raise = core (neutral)
    func test_regionShares_quads6_chest3_core3() {
        // 6 Saetze quads (lower), 3 Saetze chest (upper), 3 Saetze core (neutral) -> 0.5 / 0.25 / 0.25
        let exercises = [
            working("Back Squat", sets: 6),
            working("Bench Press", sets: 3),
            working("Lying Leg Raise", sets: 3),
        ]
        let share = PlanRegionShare(days: [day(exercises)])
        XCTAssertEqual(share.totalDirectSets, 12)
        XCTAssertEqual(share.share(of: .lower), 0.5, accuracy: 0.001)
        XCTAssertEqual(share.share(of: .upper), 0.25, accuracy: 0.001)
        XCTAssertEqual(share.share(of: .neutral), 0.25, accuracy: 0.001)
    }

    // MARK: - Cardio, Aufwaermen und zeitbasierte Tage zaehlen nicht

    func test_cardioExercises_doNotCount() {
        let cardio = ExerciseSpec(name: "Back Squat", sets: 10, repsMin: 1, repsMax: 1,
                                  restSeconds: 0, targetRir: 0, isCardio: true)
        let share = PlanRegionShare(days: [day([cardio])])
        XCTAssertEqual(share.totalDirectSets, 0)
    }

    func test_warmupRole_doesNotCount() {
        let warmup = ExerciseSpec(name: "Bench Press", sets: 2, repsMin: 10, repsMax: 12,
                                  restSeconds: 60, targetRir: 4, role: .warmup)
        let share = PlanRegionShare(days: [day([warmup])])
        XCTAssertEqual(share.totalDirectSets, 0)
    }

    func test_timeFormatDay_doesNotCount() {
        // Zeitformat-Tage werden von PlanMuscleVolume ignoriert (timeFormat != nil)
        let exercises = [working("Back Squat", sets: 5)]
        let timeDay = DaySpec(name: "AMRAP", type: .fullBody, sequenceIndex: 1,
                               exercises: exercises, timeFormat: .amrap, timeCapMinutes: 20)
        let share = PlanRegionShare(days: [timeDay])
        XCTAssertEqual(share.totalDirectSets, 0)
    }
}
