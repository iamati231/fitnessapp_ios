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
}
