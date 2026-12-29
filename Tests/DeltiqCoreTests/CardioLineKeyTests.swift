import XCTest
@testable import DeltiqCore

/// Welche Linie im Dashboard-Pace-Chart ein Cardio-Log fuellt.
final class CardioLineKeyTests: XCTestCase {

    private let runID = UUID()

    private func day(_ n: Double) -> Date { Date(timeIntervalSince1970: n * 86_400) }

    /// Nachgetragene oder importierte Laeufe haben keine Vorlagen-ID.
    func testRunWithoutTemplateIDJoinsTheSameExercise() {
        let keys = CardioLineKey.keys(for: [
            (runID, "Outdoor Run", .none, day(1)),
            (nil, "Outdoor Run", .none, day(2))
        ])
        XCTAssertEqual(keys[0], keys[1])
    }

    func testRenamedExerciseStaysOneLineUnderItsNewestName() {
        let keys = CardioLineKey.keys(for: [
            (runID, "Feierabendlauf", .none, day(2)),
            (runID, "Abendrunde", .none, day(1))
        ])
        XCTAssertEqual(keys.map(\.name), ["Feierabendlauf", "Feierabendlauf"])
    }

    /// Zwei Linien mit derselben Beschriftung waeren in der Legende nicht zu unterscheiden.
    func testTwoIDsWithTheSameNameShareOneLine() {
        let keys = CardioLineKey.keys(for: [
            (runID, "Intervalle", .none, day(1)),
            (UUID(), "Intervalle", .none, day(2))
        ])
        XCTAssertEqual(keys[0], keys[1])
    }

    func testDifferentExercisesAndEquipmentStaySeparate() {
        let keys = CardioLineKey.keys(for: [
            (runID, "Outdoor Run", .none, day(1)),
            (UUID(), "Treadmill", .none, day(2)),
            (nil, "Outdoor Run", .treadmill, day(3))
        ])
        XCTAssertEqual(Set(keys).count, 3)
        XCTAssertEqual(keys.map(\.name), ["Outdoor Run", "Treadmill", "Outdoor Run"])
    }
}
