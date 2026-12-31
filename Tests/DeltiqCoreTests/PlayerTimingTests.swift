import Foundation
import XCTest
@testable import DeltiqCore

/// Review TR1-02/03/06/09/10: die Zeitregeln der Player mit festen Zeitpunkten.
final class PlayerTimingTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private func at(_ seconds: Int) -> Date { start.addingTimeInterval(TimeInterval(seconds)) }

    // MARK: - TR1-02: gespeichertes Ende

    func testTheRunEndsAtTheLimitNotAtTheTapOnSave() {
        // 15 min AMRAP, gespeichert nach 25 min.
        let end = PlayerTiming.runEnd(start: start, pausedSeconds: 0, activeLimit: 900, now: at(1500))
        XCTAssertEqual(end, at(900))
    }

    func testPausesShiftTheEndOfTheRun() {
        let end = PlayerTiming.runEnd(start: start, pausedSeconds: 120, activeLimit: 900, now: at(86_400))
        XCTAssertEqual(end, at(1020))
    }

    func testAnEarlySaveEndsNow() {
        XCTAssertEqual(PlayerTiming.runEnd(start: start, pausedSeconds: 0, activeLimit: 900, now: at(300)), at(300))
        XCTAssertEqual(PlayerTiming.runEnd(start: start, pausedSeconds: 0, activeLimit: nil, now: at(9999)), at(9999))
    }

    func testTheLimitOfAWorkoutClosedOutsideThePlayer() {
        func limit(_ format: WorkoutTimeFormat?, cap: Int? = nil, finish: Int? = nil) -> Int? {
            PlayerTiming.activeLimitSeconds(format: format, capMinutes: cap, finishTimeSeconds: finish)
        }
        XCTAssertEqual(limit(.amrap, cap: 20), 1200)
        XCTAssertEqual(limit(.amrap), 900)
        XCTAssertEqual(limit(.emom), 720)
        XCTAssertEqual(limit(.forTime, cap: 20, finish: 754), 754)
        XCTAssertEqual(limit(.forTime, cap: 20), 1200)
        XCTAssertNil(limit(.forTime))
        XCTAssertNil(limit(.circuit, cap: 20))
        XCTAssertNil(limit(.enduranceIntervals))
        XCTAssertNil(limit(nil, cap: 60), "Krafttraining hat kein festes Ende")
    }

    // MARK: - TR1-06: verspaetete Signale

    func testASignalIsOnlyDueShortlyAfterTheEnd() {
        XCTAssertTrue(PlayerTiming.isSignalDue(end: start, now: at(2)))
        XCTAssertFalse(PlayerTiming.isSignalDue(end: start, now: at(3)))
        XCTAssertTrue(PlayerTiming.isSignalDue(end: at(60), now: start), "vorzeitig uebersprungen")
        XCTAssertTrue(PlayerTiming.isSignalDue(overshootSeconds: 2))
        XCTAssertFalse(PlayerTiming.isSignalDue(overshootSeconds: 300))
    }

    // MARK: - TR1-03: EMOM-Minuten

    func testAWitnessedEmomCountsEveryMinute() {
        let minutes = PlayerTiming.emomCreditedMinutes(totalMinutes: 12, tapped: [1], minutesSeenBeforeReopening: nil)
        XCTAssertEqual(minutes, Set(1...12))
    }

    func testReopenedAfterTheEndCountsSeenAndTappedMinutes() {
        // Nach Minute 3 den Player verlassen, Minute 4 schon angetippt.
        let minutes = PlayerTiming.emomCreditedMinutes(totalMinutes: 12, tapped: [4], minutesSeenBeforeReopening: 3)
        XCTAssertEqual(minutes, [1, 2, 3, 4])
    }

    func testReopenedWithoutAnySeenMinuteCountsOnlyTaps() {
        XCTAssertEqual(
            PlayerTiming.emomCreditedMinutes(totalMinutes: 12, tapped: [], minutesSeenBeforeReopening: 0), []
        )
        XCTAssertEqual(
            PlayerTiming.emomCreditedMinutes(totalMinutes: 10, tapped: [12], minutesSeenBeforeReopening: 30),
            Set(1...10), "nie mehr als der EMOM hat"
        )
    }

    // MARK: - TR1-09: lange Pause

    func testAPauseKeepsTheAudioForFifteenMinutes() {
        XCTAssertEqual(PlayerTiming.pausedAudioSecondsLeft(pausedSince: start, now: start), 900)
        XCTAssertEqual(PlayerTiming.pausedAudioSecondsLeft(pausedSince: start, now: at(600)), 300)
        XCTAssertEqual(PlayerTiming.pausedAudioSecondsLeft(pausedSince: start, now: at(7200)), 0)
    }
}
