import XCTest
@testable import DeltiqCore

/// Review GE2-05/GE2-06: Dauer und Systemlast von Cardio in der Tagesanalyse.
final class CardioEstimateTests: XCTestCase {

    private func set(
        sets: Int = 1, minutes: Int? = nil, km: Double? = nil, pace: Double? = nil, sport: TrainingTypeKind? = .running
    ) -> (seconds: Int, isEstimated: Bool) {
        CardioEstimate.secondsPerSet(
            sets: sets, durationMinutes: minutes, distanceKm: km, paceMinutesPerKm: pace, sport: sport)
    }

    func testAFixedDurationIsNotAnEstimate() {
        XCTAssertEqual(set(minutes: 45, km: 8).seconds, 2700)
        XCTAssertFalse(set(minutes: 45, km: 8).isEstimated)
        XCTAssertEqual(set(sets: 6, km: 0.4, pace: 5).seconds, 120)
        XCTAssertFalse(set(sets: 6, km: 0.4, pace: 5).isEstimated)
    }

    /// Sechs mal 400 m waren sechs mal 20 Minuten: ueber zwei Stunden.
    func testADistanceWithoutADurationUsesAReferencePace() {
        XCTAssertEqual(set(sets: 6, km: 0.4).seconds, 144)
        XCTAssertTrue(set(sets: 6, km: 0.4).isEstimated)
        XCTAssertEqual(set(km: 10, sport: .cycling).seconds, 1500)
    }

    func testWithoutDurationAndDistanceTwentyMinutesCoverTheWholeExercise() {
        XCTAssertEqual(set().seconds, 1200)
        XCTAssertEqual(set(sets: 4).seconds, 300)
        XCTAssertEqual(set(sets: 0).seconds, 1200)
        XCTAssertTrue(set().isEstimated)
    }

    func testBrokenValuesDoNotTrap() {
        XCTAssertEqual(set(minutes: .max / 2).seconds, 24 * 3_600)
        XCTAssertEqual(set(km: .greatestFiniteMagnitude, pace: .greatestFiniteMagnitude).seconds, 24 * 3_600)
    }

    /// Skala der Tagesanalyse: unter 15 niedrig, ab 55 sehr hoch.
    func testALongRunWeighsMoreThanAShortOne() {
        XCTAssertLessThan(CardioEstimate.systemicPoints(seconds: 20 * 60), 15)
        XCTAssertGreaterThanOrEqual(CardioEstimate.systemicPoints(seconds: 45 * 60), 15)
        XCTAssertGreaterThanOrEqual(CardioEstimate.systemicPoints(seconds: 120 * 60), 55)
    }
}
