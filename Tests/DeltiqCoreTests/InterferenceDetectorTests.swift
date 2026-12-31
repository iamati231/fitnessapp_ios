import XCTest
@testable import DeltiqCore

final class InterferenceDetectorTests: XCTestCase {
    private typealias CardioSession = (feeling: Int?, durationMin: Int, distanceKm: Double)

    private let hardRun: [CardioSession] = [(feeling: 5, durationMin: 30, distanceKm: 5)]
    private let easyRun: [CardioSession] = [(feeling: 2, durationMin: 30, distanceKm: 5)]

    private func warns(_ exercise: String, after sessions: [CardioSession]) -> Bool {
        XCTAssertTrue(ExerciseLibraryData.all.contains { $0.name == exercise }, "\(exercise) ist keine Katalogübung")
        return InterferenceDetector.shouldWarn(recentCardioSessions: sessions, plannedExerciseNames: [exercise])
    }

    func testHeavyLowerBodyLiftsWarnAfterAHardRun() {
        for name in ["Back Squat", "Conventional Deadlift", "Romanian Deadlift", "Leg Press", "Walking Lunge", "Bodyweight Hip Thrust"] {
            XCTAssertTrue(warns(name, after: hardRun), name)
        }
    }

    func testCalfRaisesOnTheLegPressAreNotHeavyCompoundLifts() {
        for name in ["Leg Press Calf Raise", "Sled Leg Press Calf Raise"] {
            XCTAssertFalse(warns(name, after: hardRun), name)
        }
    }

    func testUpperBodyLiftsNeverWarn() {
        for name in ["Bench Press", "Pull-Up"] {
            XCTAssertFalse(warns(name, after: hardRun), name)
        }
    }

    func testAnEasyRunNeverWarns() {
        XCTAssertFalse(warns("Back Squat", after: easyRun))
        XCTAssertFalse(warns("Back Squat", after: []))
    }

    /// Review AN2-10: nur die Cardio-Zeit zaehlt, nicht das ganze Training.
    func testOnlyTheCardioPartOfAMixedSessionCounts() {
        let load = InterferenceDetector.cardioLoad(
            feeling: 5, sessionMinutes: 90, cardioSeconds: 300, hasStrengthSets: true, distanceKm: 0.8)
        XCTAssertEqual(load.durationMin, 5)
        XCTAssertNil(load.feeling, "die Note gilt dem Training, hier also vor allem den Saetzen")
        XCTAssertFalse(InterferenceDetector.shouldWarn(recentCardioSessions: [load], plannedExerciseNames: ["Back Squat"]))
    }

    func testARunKeepsItsFeelingAndItsDurationWithoutALoggedTime() {
        let run = InterferenceDetector.cardioLoad(
            feeling: 4, sessionMinutes: 75, cardioSeconds: 0, hasStrengthSets: false, distanceKm: 0)
        XCTAssertEqual(run.durationMin, 75)
        XCTAssertEqual(run.feeling, 4)
        let mostlyCardio = InterferenceDetector.cardioLoad(
            feeling: 5, sessionMinutes: 60, cardioSeconds: 45 * 60, hasStrengthSets: true, distanceKm: 8)
        XCTAssertEqual(mostlyCardio.durationMin, 45)
        XCTAssertEqual(mostlyCardio.feeling, 5)
    }

    /// Review AN2-10: auch ein Altname und eine eigene Uebung werden erkannt.
    func testLegacyNamesAndOwnExercisesWarn() {
        func warns(_ name: String, muscle: MuscleGroup? = nil) -> Bool {
            InterferenceDetector.shouldWarn(
                recentCardioSessions: hardRun, plannedExerciseNames: [name],
                plannedMuscles: muscle.map { [name: $0] } ?? [:])
        }
        XCTAssertTrue(warns("Kniebeuge"), "Altname von Back Squat")
        XCTAssertTrue(warns("Mein Beintag", muscle: .quads))
        XCTAssertTrue(warns("Po-Stemmer", muscle: .glutes))
        XCTAssertFalse(warns("Meine Brustpresse", muscle: .chest))
        // Katalog-Uebungen werden weiter nur nach dem Namen bewertet.
        XCTAssertTrue(ExerciseLibraryData.all.contains { $0.name == "Leg Extension" })
        XCTAssertFalse(warns("Leg Extension", muscle: .quads))
    }
}
