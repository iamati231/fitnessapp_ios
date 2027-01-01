#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// Ein Laufband-Lauf ohne gewaehltes Geraet zaehlt in Logs und Rekorden als Laufband.
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class TreadmillEquipmentDataTests: XCTestCase {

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

    private func makeExercise(_ name: String) -> Exercise {
        let exercise = Exercise(name: name, isCardio: true)
        context.insert(exercise)
        return exercise
    }

    private func logRun(_ exercise: Exercise, km: Double, minutes: Int, day: Double) {
        let date = Date(timeIntervalSince1970: day * 86_400)
        let session = WorkoutSession(
            startTime: date, endTime: date, durationMinutes: minutes, exerciseCount: 1,
            totalSets: 1, totalVolumeKg: 0, isCompleted: true, dayName: "Test")
        context.insert(session)
        context.insert(ExerciseLog(
            date: date, setIndex: 0, weight: 0, reps: 0, rir: 0, exercise: exercise, session: session,
            distanceKm: km, durationSeconds: minutes * 60))
    }

    func testLogsResolveTheDeviceFromTheExercise() {
        let treadmill = makeExercise("Treadmill")
        treadmill.customName = "Mein Band"
        let renamed = ExerciseLog(setIndex: 0, weight: 0, reps: 0, rir: 0, exercise: treadmill)
        let outdoor = ExerciseLog(setIndex: 0, weight: 0, reps: 0, rir: 0, exercise: makeExercise("Outdoor Run"))
        let orphan = ExerciseLog(setIndex: 0, weight: 0, reps: 0, rir: 0, exercise: makeExercise("Treadmill"))
        context.insert(renamed)
        context.insert(outdoor)
        context.insert(orphan)
        orphan.exercise = nil

        XCTAssertEqual(renamed.resolvedCardioEquipment, .treadmill)
        XCTAssertEqual(outdoor.resolvedCardioEquipment, CardioEquipment.none)
        XCTAssertEqual(orphan.resolvedCardioEquipment, .treadmill)
    }

    func testRunsWithAndWithoutDeviceAreOneRecordSeries() throws {
        let chosen = makeExercise("Treadmill")
        chosen.cardioEquipment = .treadmill
        logRun(makeExercise("Treadmill"), km: 3, minutes: 20, day: 1)
        logRun(chosen, km: 5, minutes: 30, day: 2)
        try context.save()

        PersonalRecordSync.rebuild(in: context)
        try context.save()

        let records = try context.fetch(FetchDescriptor<PersonalRecordEntry>())
        XCTAssertFalse(records.isEmpty)
        // Ein Rekord braucht einen frueheren Lauf zum Vergleich: in zwei getrennten Reihen gaebe es hier keinen.
        XCTAssertEqual(Set(records.map(\.date)), [Date(timeIntervalSince1970: 2 * 86_400)])
        XCTAssertTrue(records.allSatisfy { $0.cardioEquipment == .treadmill })
    }

    func testAStoredRecordWithoutDeviceReadsAsTreadmill() {
        let entry = PersonalRecordEntry(
            date: Date(), exerciseName: "Treadmill", kindRaw: PersonalRecord.Kind.longestDistance.rawValue,
            value: 5, previousValue: 0, weightKg: 0, reps: 0)
        XCTAssertEqual(entry.cardioEquipment, .treadmill)
    }
}
#endif
