import Foundation
import XCTest
@testable import DeltiqCore

/// Audit 25.12.2026 (S6-01): der Pausenstand eines Zeit-Trainings ueberlebt den Player.
final class WorkoutPauseStoreTests: XCTestCase {
    private let suiteName = "WorkoutPauseStoreTests-\(UUID().uuidString)"
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var defaults: UserDefaults { UserDefaults(suiteName: suiteName)! }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testStoredPauseSurvivesANewPlayer() {
        let pause = WorkoutPauseStore.Pause(offset: 120, since: start.addingTimeInterval(600))
        WorkoutPauseStore.save(pause, sessionStart: start, to: defaults)

        XCTAssertEqual(WorkoutPauseStore.load(sessionStart: start, from: defaults), pause)
    }

    func testAnotherWorkoutHasNoPause() {
        WorkoutPauseStore.save(.init(offset: 120), sessionStart: start, to: defaults)

        let other = start.addingTimeInterval(3600)
        XCTAssertEqual(WorkoutPauseStore.load(sessionStart: other, from: defaults), .init())
    }

    func testTotalCountsTheRunningPause() {
        let pause = WorkoutPauseStore.Pause(offset: 120, since: start.addingTimeInterval(600))

        XCTAssertEqual(pause.total(now: start.addingTimeInterval(900)), 420)
        XCTAssertEqual(WorkoutPauseStore.Pause(offset: 120).total(now: start.addingTimeInterval(900)), 120)
    }

    /// Review TR1-03: welche EMOM-Minuten der Player gesehen hat.
    func testSeenMinutesAreKeptUntilTheWorkoutEnds() {
        XCTAssertEqual(WorkoutPauseStore.seenMinutes(sessionStart: start, from: defaults), 0)

        WorkoutPauseStore.saveSeenMinutes(3, sessionStart: start, to: defaults)
        WorkoutPauseStore.saveSeenMinutes(1, sessionStart: start, to: defaults)
        XCTAssertEqual(WorkoutPauseStore.seenMinutes(sessionStart: start, from: defaults), 3, "nie weniger")

        WorkoutPauseStore.clear(sessionStart: start, in: defaults)
        XCTAssertEqual(WorkoutPauseStore.seenMinutes(sessionStart: start, from: defaults), 0)
    }

    func testPruningDropsTheSeenMinutesOfClosedWorkouts() {
        let other = start.addingTimeInterval(3600)
        WorkoutPauseStore.saveSeenMinutes(3, sessionStart: start, to: defaults)
        WorkoutPauseStore.saveSeenMinutes(5, sessionStart: other, to: defaults)

        WorkoutPauseStore.prune(keeping: [other], in: defaults)

        XCTAssertEqual(WorkoutPauseStore.seenMinutes(sessionStart: start, from: defaults), 0)
        XCTAssertEqual(WorkoutPauseStore.seenMinutes(sessionStart: other, from: defaults), 5)
    }

    func testElapsedSecondsStandStillDuringARunningPause() {
        let pause = WorkoutPauseStore.Pause(offset: 60, since: start.addingTimeInterval(300))

        XCTAssertEqual(pause.elapsedSeconds(since: start, now: start.addingTimeInterval(10_000)), 240)
    }

    func testElapsedSecondsLeaveOutFinishedPauses() {
        let pause = WorkoutPauseStore.Pause(offset: 60)

        XCTAssertEqual(pause.elapsedSeconds(since: start, now: start.addingTimeInterval(300)), 240)
        XCTAssertEqual(pause.elapsedSeconds(since: start, now: start.addingTimeInterval(10)), 0)
    }

    func testClearRemovesOnlyThatWorkout() {
        let other = start.addingTimeInterval(3600)
        WorkoutPauseStore.save(.init(offset: 1), sessionStart: start, to: defaults)
        WorkoutPauseStore.save(.init(offset: 2), sessionStart: other, to: defaults)

        WorkoutPauseStore.clear(sessionStart: start, in: defaults)

        XCTAssertEqual(WorkoutPauseStore.load(sessionStart: start, from: defaults), .init())
        XCTAssertEqual(WorkoutPauseStore.load(sessionStart: other, from: defaults), .init(offset: 2))
    }

    func testPruneKeepsOnlyOpenWorkouts() {
        let open = start.addingTimeInterval(3600)
        WorkoutPauseStore.save(.init(offset: 1), sessionStart: start, to: defaults)
        WorkoutPauseStore.save(.init(offset: 2), sessionStart: open, to: defaults)

        WorkoutPauseStore.prune(keeping: [open], in: defaults)

        XCTAssertEqual(WorkoutPauseStore.load(sessionStart: start, from: defaults), .init())
        XCTAssertEqual(WorkoutPauseStore.load(sessionStart: open, from: defaults), .init(offset: 2))
    }
}
