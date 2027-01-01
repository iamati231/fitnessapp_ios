import XCTest
@testable import DeltiqCore

/// Ein Lauf auf der Uebung "Laufband" zaehlt als Laufband, auch wenn kein Geraet gewaehlt wurde.
final class TreadmillEquipmentTests: XCTestCase {

    func testTreadmillExerciseWithoutDeviceCountsAsTreadmill() {
        for name in ["Treadmill", "Laufband", "Walking on Incline Treadmill", "Gehen am Laufband (Steigung)"] {
            XCTAssertEqual(CardioEquipment.none.effective(forExerciseNamed: name), .treadmill, name)
        }
    }

    func testOtherExercisesKeepNoDevice() {
        for name in ["Outdoor Run", "Freier Lauf", "Elliptical", "Mein Lauf"] {
            XCTAssertEqual(CardioEquipment.none.effective(forExerciseNamed: name), CardioEquipment.none, name)
        }
        XCTAssertEqual(CardioEquipment.none.effective(forExerciseNamed: nil), CardioEquipment.none)
    }

    func testAChosenDeviceIsNeverReplaced() {
        XCTAssertEqual(CardioEquipment.ergometer.effective(forExerciseNamed: "Treadmill"), .ergometer)
    }

    /// "Laufband · Laufband" sagt nichts.
    func testTheDeviceIsNotNamedTwice() {
        XCTAssertFalse(CardioEquipment.treadmill.addsInformation(toExerciseNamed: "Laufband"))
        XCTAssertFalse(CardioEquipment.none.addsInformation(toExerciseNamed: "Freier Lauf"))
        XCTAssertTrue(CardioEquipment.treadmill.addsInformation(toExerciseNamed: "Intervalle"))
        XCTAssertTrue(CardioEquipment.ergometer.addsInformation(toExerciseNamed: "Laufband"))
    }

    // MARK: - Quelltext-Pruefung: Daten und Oberflaeche sind nur auf Apple baubar.

    private static func source(_ relativePath: String) throws -> String {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // DeltiqCoreTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // root
            .appendingPathComponent(relativePath)
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// Chart, Rekorde und Verlauf lesen das Geraet ueber diese zwei Stellen.
    func testLogsAndStoredRecordsUseTheRule() throws {
        XCTAssertTrue(try Self.source("Sources/DeltiqData/ExerciseLog.swift")
            .contains("stored.effective(forExerciseNamed: exercise?.name ?? resolvedExerciseName)"))
        XCTAssertTrue(try Self.source("Sources/DeltiqData/PersonalRecordEntry.swift")
            .contains(".effective(forExerciseNamed: exerciseName)"))
    }

    func testChartLegendAndRecordBadgeDoNotRepeatTheName() throws {
        XCTAssertTrue(try Self.source("Sources/DeltiqUI/DashboardView.swift")
            .contains("key.equipment.addsInformation(toExerciseNamed: key.name)"))
        XCTAssertTrue(try Self.source("Sources/DeltiqUI/History/PRHistoryView.swift")
            .contains("group.cardioEquipment.addsInformation(toExerciseNamed: group.exerciseName)"))
    }
}
