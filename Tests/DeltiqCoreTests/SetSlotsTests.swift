import XCTest
// Bewusst ohne `@testable`: so faellt auf, wenn `DeltiqUI` die Funktionen nicht sehen koennte.
import DeltiqCore

/// Satzzeilen im Training: Vorbelegung (`SetRow.initializeOnce`), Nummerierung und Anzahl (`ExerciseCard`).
final class SetSlotsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func log(_ weight: Double, _ reps: Int = 8, rir: Float = 2) -> SetSlots.Logged {
        SetSlots.Logged(weight: weight, reps: reps, rir: rir, date: now, sessionStartedAt: now)
    }

    private func prefill(existing: SetSlots.Logged? = nil, above: SetSlots.Logged? = nil,
                         previous: SetSlots.Logged? = nil, planned: Double? = 40) -> SetSlots.Values {
        SetSlots.prefill(existing: existing, above: above, previous: previous, planned: planned,
                         repsMin: 8, repsMax: 12, targetRir: 1, deloadRestoredAt: nil)
    }

    func testAFreshRowShowsThePlan() {
        XCTAssertEqual(prefill(), SetSlots.Values(weight: 40, reps: 10, rir: 1))
    }

    /// Ein ohne Gewicht abgehakter Satz zeigte nach dem Fortsetzen den Vorschlag - und speicherte ihn beim naechsten Haken.
    func testALoggedSetWithoutWeightStaysWithout() {
        XCTAssertNil(prefill(existing: log(0)).weight)
        XCTAssertNil(prefill(above: log(0)).weight)
        XCTAssertEqual(prefill(existing: log(22.5, 6, rir: 0)), SetSlots.Values(weight: 22.5, reps: 6, rir: 0))
    }

    /// Der eigene Eintrag vor dem Satz darueber, der vor einem frueheren Training (DEL-157).
    func testPrecedence() {
        XCTAssertEqual(prefill(existing: log(30), above: log(35), previous: log(20)).weight, 30)
        XCTAssertEqual(prefill(above: log(35), previous: log(20)).weight, 35)
        XCTAssertEqual(prefill(previous: log(20)), SetSlots.Values(weight: 20, reps: 8, rir: 2))
    }

    /// Fuer ein frueheres Training gilt weiter `SetWeightPrefill`: ein niedrigerer Plan gewinnt.
    func testALowerPlanStillBeatsAnEarlierWorkout() {
        XCTAssertEqual(prefill(previous: log(50), planned: 40).weight, 40)
    }

    func testSetsBehindARemovedOneMoveUp() {
        XCTAssertEqual([0, 2, 3].map { SetSlots.index($0, afterRemoving: 1) }, [0, 1, 2])
    }

    /// Ad-hoc-Training: nach dem Bearbeiten darf kein geloggter Satz unsichtbar weiterzaehlen.
    func testTheSetCountCoversEveryLoggedSet() {
        XCTAssertEqual(SetSlots.count(1, covering: [0, 1, 2]), 3)
        XCTAssertEqual(SetSlots.count(4, covering: [0, 1]), 4)
        XCTAssertEqual(SetSlots.count(2, covering: []), 2)
    }
}
