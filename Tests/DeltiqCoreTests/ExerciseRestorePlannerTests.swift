import XCTest
@testable import DeltiqCore

/// Which hidden row comes back when the training location changes back.
final class ExerciseRestorePlannerTests: XCTestCase {
    private typealias Row = ExerciseRestorePlanner.Row<Int>
    private typealias Restore = ExerciseRestorePlanner.Restore<Int>

    private func active(_ id: Int, replacing original: Int? = nil) -> Row {
        Row(id: id, originalID: original, isArchived: false, isHiddenByChange: false)
    }

    private func archived(_ id: Int, replacing original: Int? = nil, hidden: Bool = false) -> Row {
        Row(id: id, originalID: original, isArchived: true, isHiddenByChange: hidden)
    }

    private func plan(_ rows: [Row], fits: Set<Int>) -> [Restore] {
        ExerciseRestorePlanner.plan(rows: rows, fits: { fits.contains($0) })
    }

    // Gym -> home -> no equipment -> gym, where the home replacement ended up hidden (audit S8-08).
    func testHiddenReplacementLeadsBackToItsOriginal() {
        let rows = [archived(1), archived(2, replacing: 1, hidden: true)]
        XCTAssertEqual(plan(rows, fits: [1, 2]), [Restore(current: 2, restore: 1, obsolete: [2])])
    }

    // Same way back, but both location changes had found a replacement.
    func testReplacementOfAReplacementLeadsBackToTheFirstRow() {
        let rows = [archived(1), archived(2, replacing: 1), active(3, replacing: 2)]
        XCTAssertEqual(plan(rows, fits: [1, 2, 3]), [Restore(current: 3, restore: 1, obsolete: [3, 2])])
    }

    func testStopsAtTheOldestRowThatFits() {
        let rows = [archived(1), archived(2, replacing: 1), active(3, replacing: 2)]
        XCTAssertEqual(plan(rows, fits: [2, 3]), [Restore(current: 3, restore: 2, obsolete: [3])])
    }

    func testHiddenRowComesBackItselfWhenNothingOlderFits() {
        let rows = [archived(1), archived(2, replacing: 1, hidden: true), archived(3, hidden: true)]
        XCTAssertEqual(plan(rows, fits: [2, 3]), [
            Restore(current: 2, restore: 2, obsolete: []),
            Restore(current: 3, restore: 3, obsolete: [])
        ])
    }

    func testActiveReplacementStaysWhenNoOriginalFits() {
        XCTAssertEqual(plan([archived(1), active(2, replacing: 1)], fits: [2]), [])
    }

    // In-workout swaps and regenerated days archive rows without the marker. Those stay archived.
    func testRowsArchivedWithoutTheMarkerDoNotComeBack() {
        let rows = [archived(1), active(2), archived(3, replacing: 2)]
        XCTAssertEqual(plan(rows, fits: [1, 2, 3]), [])
    }

    // A "this workout only" swap leaves an archived row linked to the live plan row.
    func testWorkoutSwapRowLinkedToTheSlotIsLeftAlone() {
        let rows = [archived(1), active(2, replacing: 1), archived(3, replacing: 2)]
        XCTAssertEqual(plan(rows, fits: [1, 2, 3]), [Restore(current: 2, restore: 1, obsolete: [2])])
    }

    func testAnActiveOriginalEndsTheChain() {
        XCTAssertEqual(plan([active(1), active(2, replacing: 1)], fits: [1, 2]), [])
    }

    // Links can also come from an imported backup.
    func testLinkLoopChangesNothing() {
        let rows = [archived(1, replacing: 2, hidden: true), archived(2, replacing: 1, hidden: true)]
        XCTAssertEqual(plan(rows, fits: [1, 2]), [])
    }

    func testTwoSlotsNeverShareARow() {
        let rows = [archived(1), active(2, replacing: 1), active(3, replacing: 1)]
        XCTAssertEqual(plan(rows, fits: [1, 2, 3]), [Restore(current: 2, restore: 1, obsolete: [2])])
    }
}
