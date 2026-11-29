#if canImport(SwiftData)
import XCTest
import SwiftData
@testable import DeltiqData
import DeltiqCore

/// `ExerciseEditorView` laesst `isCompound`, `smartProgressionEnabled`,
/// `progressionStep` und `cardioEquipment` pro Uebung editieren. Bis zu diesem
/// Fix fehlten alle vier im Hash von `currentContentFingerprint` - ein reines
/// Editor-Update dieser Felder waere vom "neu rechnen"-Schutzmechanismus
/// kommentarlos verworfen worden (gleiche Fehlerklasse wie die bereits
/// abgedeckten `endurance*`-Felder, siehe `TrainingDayEnduranceIntervalFieldsTests`).
@available(iOS 17.0, macOS 14.0, *)
@MainActor
final class TrainingDayExerciseEditorFieldsFingerprintTests: XCTestCase {

    var container: ModelContainer!

    override func setUpWithError() throws {
        let schema = Schema(AppSchema.types)
        let config = ModelConfiguration(isStoredInMemoryOnly: true)
        container = try ModelContainer(for: schema, configurations: config)
    }

    override func tearDownWithError() throws {
        container = nil
    }

    private func makeDayWithExercise() -> (TrainingDay, Exercise) {
        let day = TrainingDay(name: "Oberkoerper", weekday: 1, type: .fullBody)
        let exercise = Exercise(name: "Bankdruecken", day: day)
        return (day, exercise)
    }

    func testFingerprintChangesWhenIsCompoundChanges() throws {
        let context = container.mainContext
        let (day, exercise) = makeDayWithExercise()
        context.insert(day)
        context.insert(exercise)

        let baseline = day.currentContentFingerprint

        exercise.isCompound = true
        XCTAssertNotEqual(day.currentContentFingerprint, baseline, "isCompound-Aenderung muss den Fingerprint aendern")

        exercise.isCompound = false
        XCTAssertEqual(day.currentContentFingerprint, baseline, "Zuruecksetzen auf den Ausgangswert muss wieder denselben Fingerprint ergeben")
    }

    func testFingerprintChangesWhenSmartProgressionEnabledChanges() throws {
        let context = container.mainContext
        let (day, exercise) = makeDayWithExercise()
        context.insert(day)
        context.insert(exercise)

        let baseline = day.currentContentFingerprint

        exercise.smartProgressionEnabled = false
        XCTAssertNotEqual(day.currentContentFingerprint, baseline, "smartProgressionEnabled-Aenderung muss den Fingerprint aendern")
    }

    func testFingerprintChangesWhenProgressionStepChanges() throws {
        let context = container.mainContext
        let (day, exercise) = makeDayWithExercise()
        context.insert(day)
        context.insert(exercise)

        let baseline = day.currentContentFingerprint

        exercise.progressionStep = 5.0
        XCTAssertNotEqual(day.currentContentFingerprint, baseline, "progressionStep-Aenderung muss den Fingerprint aendern")
    }

    func testFingerprintChangesWhenCardioEquipmentChanges() throws {
        let context = container.mainContext
        let (day, exercise) = makeDayWithExercise()
        context.insert(day)
        context.insert(exercise)

        let baseline = day.currentContentFingerprint

        exercise.cardioEquipment = .treadmill
        XCTAssertNotEqual(day.currentContentFingerprint, baseline, "cardioEquipment-Aenderung muss den Fingerprint aendern")
    }
}
#endif
