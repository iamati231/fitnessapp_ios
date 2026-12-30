import XCTest

/// Review PL2-02: das Vorschlagsgewicht war roh an die kg-Groesse gebunden - in lbs eingegebene 135 wurden als
/// 135 kg gespeichert.
final class ExerciseEditorWeightUnitTests: XCTestCase {

    func testTheSuggestedWeightFieldConvertsBetweenTheChosenUnitAndKg() throws {
        let source = try UISourceScan.contents(of: "Workout/ExerciseEditorView.swift")
        XCTAssertTrue(source.contains("@AppStorage(\"weight_unit\")"))
        let body = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private var suggestedWeightBinding: Binding<Double?>", in: source))
        XCTAssertTrue(body.contains("unit.fromKg"), body)
        XCTAssertTrue(body.contains("unit.toKg"), body)
        XCTAssertTrue(source.contains("value: suggestedWeightBinding"))
        XCTAssertFalse(source.contains("get: { exercise.suggestedWeight },"), "die rohe kg-Bindung")
    }
}
