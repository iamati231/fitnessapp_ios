import Foundation
import XCTest

/// Audit 25.12.2026, Paket Training/Player: Wege zurueck ins laufende Training (S1-02, S1-08).
final class WorkoutNavigationAuditTests: XCTestCase {

    // MARK: - S1-02: ein sichtbarer Player wird nicht neu aufgebaut

    func testLiveActivityTapKeepsTheRunningPlayer() throws {
        let root = try UISourceScan.code(of: "RootView.swift")
        let tap = try body("private func handleOpenActiveWorkout() {", in: root)
        XCTAssertTrue(tap.contains("navigation.showPlayer(for: session)"))
        XCTAssertFalse(tap.contains("workoutPath = NavigationPath()"))
    }

    func testResumeFromTheDashboardKeepsTheRunningPlayer() throws {
        let dashboard = try UISourceScan.code(of: "DashboardView.swift")
        for marker in ["private func resumeSession(", "private func resumeOpenSession("] {
            let resume = try body(marker, in: dashboard)
            XCTAssertTrue(resume.contains("navigation.showPlayer(for: session)"), marker)
            XCTAssertFalse(resume.contains("workoutPath = NavigationPath()"), marker)
        }
    }

    func testTheShownPlayerIsForgottenOnceItLeavesTheStack() throws {
        let navigation = try UISourceScan.code(of: "AppNavigation.swift")
        XCTAssertTrue(navigation.contains("newValue.count < playerDepth"))
        // Ganze Signatur: der Standardwert `{ _ in }` hat selbst Klammern.
        let show = try body(
            "func showPlayer(for session: WorkoutSession, parents: (inout NavigationPath) -> Void = { _ in }) {",
            in: navigation
        )
        let keep = try XCTUnwrap(show.range(of: "return"))
        let rebuild = try XCTUnwrap(show.range(of: "workoutPath = NavigationPath()"))
        XCTAssertLessThan(keep.lowerBound, rebuild.lowerBound)

        let workoutRoot = try UISourceScan.code(of: "Workout/WorkoutRootView.swift")
        XCTAssertTrue(workoutRoot.contains("navigation.playerDidAppear(route.session)"))
    }

    // MARK: - S1-08: "Altes fortsetzen" loescht keine Uebungen

    func testResumingFromTheConflictDialogDoesNotPushAForeignPlan() throws {
        let dashboard = try UISourceScan.code(of: "DashboardView.swift")
        let resume = try body("private func resumeAnyOpenFromConflict() {", in: dashboard)
        XCTAssertTrue(resume.contains("resumeOpenSession(open)"))
        XCTAssertFalse(resume.contains("activePlans.first"))
    }

    func testTheDayEditorKeepsADayThatStillHasAWorkout() throws {
        let editor = try UISourceScan.code(of: "Workout/DayEditorView.swift")
        let sweep = try body("private func sweepAbandonedAdHocDayIfNeeded() {", in: editor)
        XCTAssertTrue(sweep.contains("day.sessions.isEmpty"))
    }

    /// `session.dayName` ist leer bei spontanen Trainings und in der Sprache des Starts.
    func testTheConflictDialogNamesTheWorkoutInTheAppLanguage() throws {
        let dashboard = try UISourceScan.code(of: "DashboardView.swift")
        XCTAssertFalse(dashboard.contains("let dayName = open.dayName"))
        XCTAssertTrue(dashboard.contains("let dayName = open.displayDayName"))
    }

    // MARK: - Hilfen

    private func body(_ marker: String, in source: String) throws -> String {
        try XCTUnwrap(UISourceScan.functionBody(startingAt: marker, in: source), "nicht gefunden: \(marker)")
    }
}
