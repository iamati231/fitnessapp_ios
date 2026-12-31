import XCTest
import DeltiqCore

/// Getippte, noch nicht abgehakte Werte je Satz (`SetRow`).
final class SetDraftsTests: XCTestCase {
    private func typed(_ weight: Double?, _ reps: Int = 8) -> SetDrafts<String>.Values {
        SetDrafts<String>.Values(weight: weight, reps: reps, rir: 2, distanceText: "", durationText: "")
    }

    private func draft(_ drafts: SetDrafts<String>, _ set: Int, exercise: String = "bench",
                       session: String = "monday") -> SetDrafts<String>.Values? {
        drafts.values(session: session, exercise: exercise, set: set)
    }

    func testADraftIsKeptUntilItIsForgotten() {
        var drafts = SetDrafts<String>()
        drafts.keep(typed(82.5), session: "monday", exercise: "bench", set: 1)
        XCTAssertEqual(draft(drafts, 1), typed(82.5))
        XCTAssertNil(draft(drafts, 0))
        XCTAssertNil(draft(drafts, 1, exercise: "squat"))
        XCTAssertNil(draft(drafts, 1, session: "friday"))

        drafts.keep(nil, session: "monday", exercise: "bench", set: 1)
        XCTAssertNil(draft(drafts, 1))
    }

    /// Satz 1 geloescht: die getippten Werte aus Satz 3 gehoeren danach zu Satz 2.
    func testRemovingASetMovesTheDraftsBehindItUp() {
        var drafts = SetDrafts<String>()
        drafts.keep(typed(80), session: "monday", exercise: "bench", set: 0)
        drafts.keep(typed(90), session: "monday", exercise: "bench", set: 2)
        drafts.keep(typed(40), session: "monday", exercise: "squat", set: 2)

        drafts.removeSet(0, session: "monday", exercise: "bench")

        XCTAssertNil(draft(drafts, 0))
        XCTAssertEqual(draft(drafts, 1), typed(90))
        XCTAssertNil(draft(drafts, 2))
        XCTAssertEqual(draft(drafts, 2, exercise: "squat"), typed(40))
    }
}
