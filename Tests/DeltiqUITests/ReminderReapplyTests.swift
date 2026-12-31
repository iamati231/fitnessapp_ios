import XCTest

/// Review ES-08: Erlaubt jemand die Mitteilungen erst spaeter in iOS, muessen die
/// Erinnerungen bei der Rueckkehr in die App geplant werden, nicht erst beim Kaltstart.
final class ReminderReapplyTests: XCTestCase {
    func testReturningToTheAppSchedulesTheStoredReminders() throws {
        let root = try UISourceScan.code(of: "RootView.swift")
        let onChange = try XCTUnwrap(
            UISourceScan.functionBody(startingAt: ".onChange(of: scenePhase)", in: root)
        )
        XCTAssertTrue(onChange.contains("phase == .active"))
        XCTAssertTrue(onChange.contains("ReminderPreferencesApplier.applyStoredSchedules()"))
    }
}
