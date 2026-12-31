import XCTest

/// Verdrahtung der Review-Befunde im Onboarding (OB-*). Quelltext-Pruefung: `OnboardingView` hat keine testbare
/// Laufzeit-Oberflaeche.
final class OnboardingReviewFixesTests: XCTestCase {

    private func code() throws -> String {
        try UISourceScan.code(of: "OnboardingView.swift")
    }

    private func body(of marker: String) throws -> String {
        try XCTUnwrap(UISourceScan.functionBody(startingAt: marker, in: try code()), "\(marker) nicht gefunden")
    }

    /// OB-02: ohne Schalter im Onboarding sind die Erinnerungen dort aus, solange nichts gespeichert ist.
    func testOnboardingSeedsTheRemindersWithItsOwnDefaults() throws {
        XCTAssertTrue(try code().contains("ReminderPreferences.loadForOnboarding()"))
    }

    /// OB-14: der Modus beider Sheets reist als Item mit; ein zweites, im selben Tipp gesetztes Flag las der
    /// erste Aufbau noch alt.
    func testStartCheckAndBuilderSheetsCarryTheirModeAsTheSheetItem() throws {
        let source = try code()
        XCTAssertTrue(source.contains(".sheet(item: $baselineCheckEntry)"))
        XCTAssertTrue(source.contains(".sheet(item: $planBuilderEntry)"))
    }

    /// OB-15: solange eine Sicherung eingelesen wird, fuehrt weder "Weiter" noch "Fertig" weiter - sonst entstehen
    /// zwei Profile (das eingelesene und das aus dem Onboarding).
    func testRunningBackupImportBlocksContinueAndFinish() throws {
        XCTAssertTrue(try body(of: "private var stepNavigationBar: some View {").contains("|| backupImportRunning)"))
        XCTAssertTrue(try body(of: "private func finishOnboarding() {").contains("!backupImportRunning"))
    }
}
