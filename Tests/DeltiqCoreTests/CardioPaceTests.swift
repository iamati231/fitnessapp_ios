import XCTest
@testable import DeltiqCore

/// Audit S11-02: Gehzeiten zum Auf- und Auslaufen dürfen die Lauf-Pace nicht
/// verlangsamen.
final class CardioPaceTests: XCTestCase {

    private func run(_ km: Double?, _ seconds: Int?) -> CardioPace.Sample {
        .init(exerciseName: "Easy Run", distanceKm: km, durationSeconds: seconds)
    }

    private func walk(_ km: Double?, _ seconds: Int?) -> CardioPace.Sample {
        .init(exerciseName: "Warm-Up Walk", distanceKm: km, durationSeconds: seconds)
    }

    private func assertTotals(
        _ samples: [CardioPace.Sample], keepWalkingOnly: Bool = false,
        km: Double, seconds: Int, file: StaticString = #filePath, line: UInt = #line
    ) {
        let totals = CardioPace.totals(samples, keepWalkingOnlySessions: keepWalkingOnly)
        XCTAssertEqual(totals?.distanceKm ?? -1, km, accuracy: 1e-9, file: file, line: line)
        XCTAssertEqual(totals?.durationSeconds ?? -1, seconds, file: file, line: line)
    }

    /// 5 min Gehen + 8 km in 45 min + 5 min Gehen: 5:37 /km, nicht 6:52 /km.
    func testWalkTimeWithoutDistanceDoesNotSlowTheRun() {
        assertTotals([walk(nil, 300), run(8, 2_700), walk(nil, 300)], km: 8, seconds: 2_700)
    }

    func testWalkWithDistanceIsStillLeftOut() {
        assertTotals(
            [walk(0.4, 300),
             .init(exerciseName: "Walking on Incline Treadmill", distanceKm: 0.5, durationSeconds: 600),
             run(8, 2_700)],
            km: 8, seconds: 2_700)
    }

    func testHalfFilledSetsAreSkippedInBothDirections() {
        assertTotals([run(2, nil), run(nil, 600), run(0, 600), run(8, 2_700)], km: 8, seconds: 2_700)
    }

    func testWalkOnlySessionKeepsItsPaceOnlyWhenAsked() {
        assertTotals([walk(3, 2_400)], keepWalkingOnly: true, km: 3, seconds: 2_400)
        XCTAssertNil(CardioPace.totals([walk(3, 2_400)], keepWalkingOnlySessions: false))
    }

    /// Kraft plus Gehen: die Einheit ist "nur Gehen", was die Pace angeht. Ein
    /// Kraftsatz oder ein Satz ohne Strecke darf sie nicht zum Verschwinden bringen.
    func testStrengthSetsDoNotHideTheWalkPace() {
        let bench = CardioPace.Sample(exerciseName: "Bench Press", distanceKm: nil, durationSeconds: nil)
        let bike = CardioPace.Sample(exerciseName: "Stationary Bike (Easy)", distanceKm: nil, durationSeconds: 600)
        assertTotals([bench, bike, walk(2, 1_200)], keepWalkingOnly: true, km: 2, seconds: 1_200)
        XCTAssertNil(CardioPace.totals([bench, walk(2, 1_200)], keepWalkingOnlySessions: false))
    }

    func testNothingUsableGivesNil() {
        XCTAssertNil(CardioPace.totals([], keepWalkingOnlySessions: true))
        XCTAssertNil(CardioPace.totals([run(5, nil), run(nil, 1_800)], keepWalkingOnlySessions: true))
    }

    /// Fortschritt: die Pace nimmt die gepaarte Strecke, die Gesamtstrecke bleibt.
    func testProgressPaceUsesThePacedDistance() {
        let day = Date(timeIntervalSince1970: 1_750_000_000)
        let activity = TrainingActivity(
            date: day, runningDistanceKm: 8.8, runningDurationSeconds: 3_300, isRunning: true,
            isCrossTrainingOnly: false, hasAmbiguousCardio: false, hasStrengthActivity: false,
            strengthSetCount: 0, strengthVolumeKg: 0,
            runningPaceDistanceKm: 8, runningPaceDurationSeconds: 2_700)

        let stats = CardioProgressCalculator.overviewStats(activities: [activity], period: .allTime, now: day)
        let weeks = CardioProgressCalculator.weeklyPoints(activities: [activity], period: .allTime, now: day)

        XCTAssertEqual(stats.totalDistanceKm, 8.8, accuracy: 1e-9)
        XCTAssertEqual(stats.bestPaceMinPerKm ?? -1, 5.625, accuracy: 1e-9)
        XCTAssertEqual(weeks.last?.runningDistanceKm ?? -1, 8.8, accuracy: 1e-9)
        XCTAssertEqual(weeks.last?.averagePaceMinutesPerKm ?? -1, 5.625, accuracy: 1e-9)
    }
}
