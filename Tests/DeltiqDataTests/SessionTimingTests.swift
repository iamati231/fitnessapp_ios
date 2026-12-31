#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Die Anbindung von `SessionDurationEstimator` an die SwiftData-Session:
/// `finalizeTiming` (Beenden) und `repairDuration` (bestehende Laeufe). Die
/// Regel selbst ist in `SessionDurationEstimatorTests` (Core) abgedeckt.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class SessionTimingTests: XCTestCase {

    var container: ModelContainer!

    override func setUpWithError() throws {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: config)
    }

    override func tearDownWithError() throws {
        container = nil
    }

    private var context: ModelContext { container.mainContext }
    private let start = Date(timeIntervalSince1970: 1_760_000_000)

    // MARK: - Builders

    private func makeSession(durationMinutes: Int = 0) -> WorkoutSession {
        let session = WorkoutSession(
            startTime: start,
            endTime: start,
            durationMinutes: durationMinutes,
            exerciseCount: 1,
            totalSets: 0,
            totalVolumeKg: 0,
            isCompleted: false,
            dayName: "Test"
        )
        context.insert(session)
        return session
    }

    /// Ein Cardio-Satz mit Distanz und eingetragener Zeit.
    private func addRun(to session: WorkoutSession, seconds: Int, km: Double) {
        let log = ExerciseLog(
            date: start, setIndex: 0, weight: 0, reps: 0, rir: 0,
            session: session, distanceKm: km, durationSeconds: seconds
        )
        log.exerciseNameSnapshot = "Outdoor Run"
        log.exerciseIsCardioSnapshot = true
        context.insert(log)
        try? context.save()
    }

    private func addLifts(to session: WorkoutSession, count: Int) {
        for index in 0..<count {
            let log = ExerciseLog(
                date: start, setIndex: index, weight: 80, reps: 8, rir: 2, session: session
            )
            log.exerciseNameSnapshot = "Bankdruecken"
            context.insert(log)
        }
        try? context.save()
    }

    // MARK: - finalizeTiming

    /// Der Fall aus dem Screenshot: Lauf (4,51 km in 25:56) eine Minute nach dem
    /// Start eingetragen und beendet.
    func testRetroLoggedRunGetsTheLoggedTimeAndEndsAtFinish() {
        let session = makeSession()
        addRun(to: session, seconds: 25 * 60 + 56, km: 4.51)
        let end = start.addingTimeInterval(60)

        let estimate = session.finalizeTiming(endingAt: end)

        XCTAssertEqual(estimate.basis, .loggedCardioTime)
        // Abgerundet wie ueberall (nie 26), der Beginn aber sekundengenau.
        XCTAssertEqual(session.durationMinutes, 25)
        XCTAssertEqual(session.endTime, end)
        XCTAssertEqual(session.startTime, end.addingTimeInterval(-Double(25 * 60 + 56)))
        // Beginn, Ende und Dauer passen zusammen.
        XCTAssertEqual(session.endTime.timeIntervalSince(session.startTime), Double(25 * 60 + 56), accuracy: 0.001)
    }

    /// Ein einzelner Lauf ist das ganze Training: Auch wenn die Wanduhr laenger war
    /// (Training vor dem Loslaufen gestartet), ist die eingetragene Zeit die Dauer.
    func testSingleRunTakesItsRunTimeEvenWhenTheWallClockIsLonger() {
        let session = makeSession()
        addRun(to: session, seconds: 25 * 60 + 56, km: 4.51)
        let end = start.addingTimeInterval(27 * 60 + 10)

        let estimate = session.finalizeTiming(endingAt: end)

        XCTAssertEqual(estimate.basis, .loggedCardioTime)
        XCTAssertEqual(session.durationMinutes, 25)
        XCTAssertEqual(session.endTime, end)
        XCTAssertEqual(session.startTime, end.addingTimeInterval(-Double(25 * 60 + 56)))
        XCTAssertEqual(session.exactDurationText, "25:56")
    }

    /// Mehrere Cardio-Saetze (z.B. Intervalle mit Pausen) behalten die Wanduhr.
    func testSeveralCardioSetsKeepALongerWallClockAndTheStart() {
        let session = makeSession()
        addRun(to: session, seconds: 300, km: 0.5)
        addRun(to: session, seconds: 25 * 60 + 56, km: 4.51)
        let end = start.addingTimeInterval(40 * 60)

        let estimate = session.finalizeTiming(endingAt: end)

        XCTAssertEqual(estimate.basis, .measured)
        XCTAssertEqual(session.durationMinutes, 40)
        XCTAssertEqual(session.startTime, start)
    }

    func testRetroLoggedStrengthIsEstimatedFromTheSets() {
        let session = makeSession()
        addLifts(to: session, count: 12)
        let end = start.addingTimeInterval(180)

        let estimate = session.finalizeTiming(endingAt: end)

        XCTAssertEqual(estimate.basis, .estimatedFromSets)
        XCTAssertEqual(session.durationMinutes, 27)   // 12 x (45 s + 90 s Standardpause)
        XCTAssertEqual(session.startTime, end.addingTimeInterval(-27 * 60))
    }

    func testLiveStrengthKeepsTheWallClock() {
        let session = makeSession()
        addLifts(to: session, count: 12)
        let end = start.addingTimeInterval(40 * 60)

        session.finalizeTiming(endingAt: end)

        XCTAssertEqual(session.durationMinutes, 40)
        XCTAssertEqual(session.startTime, start)
    }

    /// Nie ausgefuellte Platzhalter-Zeilen zaehlen nicht als Saetze.
    func testPlaceholderRowsDoNotTriggerAnEstimate() {
        let session = makeSession()
        for index in 0..<5 {
            context.insert(ExerciseLog(
                date: start, setIndex: index, weight: 0, reps: 0, rir: 0, session: session
            ))
        }
        try? context.save()

        let estimate = session.finalizeTiming(endingAt: start.addingTimeInterval(30))

        XCTAssertEqual(estimate.basis, .measured)
        XCTAssertEqual(session.durationMinutes, 0)
        XCTAssertEqual(session.startTime, start)
    }

    // MARK: - Genaue Dauer

    func testExactDurationTextShowsTheSecondsWhenStartAndEndMatch() {
        let session = makeSession()
        addRun(to: session, seconds: 25 * 60 + 56, km: 4.51)
        session.finalizeTiming(endingAt: start.addingTimeInterval(60))

        XCTAssertEqual(session.exactDurationSeconds, 25 * 60 + 56)
        XCTAssertEqual(session.exactDurationText, "25:56")
    }

    /// Live gelaufen, Start einige Sekunden nach dem Loslaufen: Die Dauer ist die
    /// eingetragene Laufzeit, nicht die etwas kuerzere Wanduhr.
    func testBarelyShorterWallClockStillShowsTheLoggedRunTime() {
        let session = makeSession()
        addRun(to: session, seconds: 32 * 60 + 53, km: 5.03)
        session.finalizeTiming(endingAt: start.addingTimeInterval(32 * 60 + 41))

        XCTAssertEqual(session.durationMinutes, 32)
        XCTAssertEqual(session.exactDurationText, "32:53")
    }

    func testLiveSessionShowsItsWallClockToTheSecond() {
        let session = makeSession()
        addLifts(to: session, count: 12)
        session.finalizeTiming(endingAt: start.addingTimeInterval(40 * 60 + 7))

        XCTAssertEqual(session.exactDurationText, "40:07")
    }

    /// Nach einer im Verlauf geaenderten Dauer passen Beginn und Ende nicht mehr:
    /// nur die Minuten sind verlaesslich.
    func testNoExactDurationAfterTheDurationWasEditedInTheHistory() {
        let session = makeSession()
        addLifts(to: session, count: 12)
        session.finalizeTiming(endingAt: start.addingTimeInterval(40 * 60 + 7))
        session.durationMinutes = 45

        XCTAssertNil(session.exactDurationSeconds)
        XCTAssertNil(session.exactDurationText)
    }

    // MARK: - moveStart (Beginn im Verlauf geaendert)

    /// Review TR3-06: a changed start moves the end and the set dates along; the duration stays.
    func testMovingTheStartMovesEndAndSetDates() {
        let session = makeSession(durationMinutes: 45)
        session.endTime = start.addingTimeInterval(45 * 60)
        addLifts(to: session, count: 2)
        let newStart = start.addingTimeInterval(-2 * 86_400)

        session.moveStart(to: newStart)

        XCTAssertEqual(session.startTime, newStart)
        XCTAssertEqual(session.endTime, newStart.addingTimeInterval(45 * 60))
        XCTAssertEqual(session.logs.map(\.date), [newStart, newStart])
        XCTAssertEqual(session.durationMinutes, 45)
    }

    // MARK: - repairDuration (bestehende Einheiten)

    /// Alter nachgetragener Lauf: 1 Min gespeichert, Beginn und Ende bleiben
    /// (Rueckdatieren!), die Dauer wird die Laufzeit, die Anzeige genau.
    func testRepairSetsAnOldRunToItsRunTimeAndLeavesTheTimesAlone() {
        let session = makeSession(durationMinutes: 1)
        session.endTime = start.addingTimeInterval(60)
        addRun(to: session, seconds: 25 * 60 + 56, km: 4.51)

        XCTAssertTrue(session.repairDuration())

        XCTAssertEqual(session.durationMinutes, 25)
        XCTAssertEqual(session.startTime, start)
        XCTAssertEqual(session.endTime, start.addingTimeInterval(60))
        // Die Anzeige nimmt die Laufzeit, obwohl Beginn und Ende 1 Min auseinanderliegen.
        XCTAssertEqual(session.exactDurationText, "25:56")
        // Zweiter Lauf: nichts mehr zu tun.
        XCTAssertFalse(session.repairDuration())
    }

    /// Alter Lauf, bei dem das Training vor dem Loslaufen gestartet wurde: die
    /// gespeicherte Wanduhr ist laenger als der Lauf und wird gekuerzt.
    func testRepairShortensAnOldRunWhoseWallClockWasLonger() {
        let session = makeSession(durationMinutes: 33)
        session.endTime = start.addingTimeInterval(33 * 60 + 12)
        addRun(to: session, seconds: 25 * 60 + 56, km: 4.51)

        XCTAssertTrue(session.repairDuration())

        XCTAssertEqual(session.durationMinutes, 25)
        XCTAssertEqual(session.exactDurationText, "25:56")
    }

    /// Eine im Verlauf geaenderte Dauer (die nicht zur Laufzeit passt) zeigt keine
    /// Sekunden. Die Reparatur beim App-Start laeuft nur einmalig; nach einem Import
    /// oder Restore (`repairAfterImport`) wird ein Einzel-Lauf wieder auf seine
    /// Laufzeit gesetzt.
    func testAManuallyEditedDurationShowsOnlyMinutes() {
        let session = makeSession(durationMinutes: 30)
        session.endTime = start.addingTimeInterval(60)
        addRun(to: session, seconds: 25 * 60 + 56, km: 4.51)

        XCTAssertNil(session.exactDurationText)
    }

    func testRepairNeverTouchesStrengthOrLongerSeveralSetSessions() {
        let strength = makeSession(durationMinutes: 2)
        addLifts(to: strength, count: 12)
        XCTAssertFalse(strength.repairDuration())
        XCTAssertEqual(strength.durationMinutes, 2)

        // Mehrere Cardio-Saetze mit plausibler (laengerer) Dauer.
        let intervals = makeSession(durationMinutes: 45)
        addRun(to: intervals, seconds: 300, km: 0.5)
        addRun(to: intervals, seconds: 25 * 60 + 56, km: 4.51)
        XCTAssertFalse(intervals.repairDuration())
        XCTAssertEqual(intervals.durationMinutes, 45)
    }
}
#endif
