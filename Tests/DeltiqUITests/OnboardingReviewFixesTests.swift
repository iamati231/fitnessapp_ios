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

    /// OB-03: der Freigabestatus meldet nur, ob das Gewicht geschrieben werden darf. Gelesen wird trotzdem, und
    /// "verweigert" steht erst da, wenn nichts ankam.
    func testTheHealthPrefillDoesNotDependOnTheWriteStatus() throws {
        let row = try body(of: "@ViewBuilder private var healthKitActionRow: some View {")
        XCTAssertFalse(row.contains("healthKit.authorizationStatus == .sharingAuthorized"),
                       "nach der Anfrage wird immer gelesen")
        let denied = try XCTUnwrap(row.range(of: "case .sharingDenied:"))
        let afterDenied = String(row[denied.upperBound...])
        XCTAssertTrue(afterDenied.contains("healthKitSnapshotWasEmpty"))
        XCTAssertTrue(afterDenied.contains("healthKitPullButton"))
        XCTAssertTrue(try body(of: "private func pullHealthKitSnapshot() async {").contains(
            "healthKitSnapshotWasEmpty = !snapshot.hasApplicableProfileFields && snapshot.weightKg == nil"))
    }

    /// OB-11: ohne gewaehltes (oder aus Health uebernommenes) Geburtsdatum ab dem Mindestalter geht es nicht weiter,
    /// und das Profil bietet spaeter kein juengeres Datum an.
    func testBirthDateMustBeChosenAndReachTheMinimumAge() throws {
        XCTAssertTrue(try body(of: "private func validatePersonalInfo() -> Bool {")
            .contains("guard birthDateWasEdited, BodyCalculations.meetsMinimumAge(birthDate: birthDate)"))
        XCTAssertTrue(try code().contains("in: Self.minBirthDate ... BodyCalculations.latestBirthDate()"))
        XCTAssertTrue(try body(of: "private func pullHealthKitSnapshot() async {").contains("birthDateWasEdited = true"))
        let editor = try UISourceScan.code(of: "Settings/ProfileEditorView.swift")
        XCTAssertTrue(editor.contains("max(profile.birthDate, BodyCalculations.latestBirthDate())"))
    }

    /// OB-02: auch nach einem Sicherungs-Import im Onboarding ist nur an, was die Sicherung als an mitbringt.
    func testBackupImportInOnboardingTurnsOnNothingUnchosen() throws {
        let handler = try body(of: "private func handleBackupImport(_ result: Result<[URL], Error>) {")
        XCTAssertTrue(handler.contains("let reminders = ReminderPreferences.settleForOnboarding()"))
    }

    /// OB-11: auch der Health-Abruf im Profil bietet kein Datum unter dem Mindestalter an.
    func testTheProfileHealthPullDropsAnUnderageBirthDate() throws {
        let editor = try UISourceScan.code(of: "Settings/ProfileEditorView.swift")
        let pull = try XCTUnwrap(UISourceScan.functionBody(
            startingAt: "private func requestHealthPull() async {", in: editor))
        XCTAssertTrue(pull.contains("BodyCalculations.meetsMinimumAge(birthDate: dob)"))
    }

    /// OB-03 im Profil: auch ohne Schreibfreigabe fuer das Gewicht wird gelesen.
    func testTheProfileHealthPullDoesNotDependOnTheWriteStatus() throws {
        let editor = try UISourceScan.code(of: "Settings/ProfileEditorView.swift")
        XCTAssertTrue(editor.contains("case .sharingAuthorized, .sharingDenied:"))
        XCTAssertFalse(editor.contains("healthKit.authorizationStatus == .sharingAuthorized"),
                       "nach der Anfrage wird immer gelesen")
    }

    /// OB-11: ein gesperrtes "Weiter" hat unter dem Feld eine Begruendung.
    func testEveryReasonForABlockedFirstStepIsShownAtItsField() throws {
        let step = try body(of: "private var personalInfoStep: some View {")
        for key in ["onboarding.birthdate.required", "heightRangeHint", "weightRangeHint"] {
            XCTAssertTrue(step.contains(key), "\(key) fehlt")
        }
    }

    /// OB-14: der Modus beider Sheets reist als Item mit; ein zweites, im selben Tipp gesetztes Flag las der
    /// erste Aufbau noch alt.
    func testStartCheckAndBuilderSheetsCarryTheirModeAsTheSheetItem() throws {
        let source = try code()
        XCTAssertTrue(source.contains(".sheet(item: $baselineCheckEntry)"))
        XCTAssertTrue(source.contains(".sheet(item: $planBuilderEntry)"))
    }

    /// OB-18: die Antworten werden gemerkt und erst verworfen, wenn das Profil gespeichert ist, eine Sicherung eines
    /// mitbringt oder die App zurueckgesetzt wird.
    func testTheAnswersSurviveARestartUntilAProfileExists() throws {
        XCTAssertTrue(try body(of: "public init() {").contains("OnboardingDraft.load()"))
        XCTAssertTrue(try code().contains(".onChange(of: currentDraft) { _, draft in draft.save() }"))

        let finish = try body(of: "private func finishOnboarding() {")
        let failedSave = try XCTUnwrap(finish.range(of: "profileSaveFailed = true"))
        let cleared = try XCTUnwrap(finish.range(of: "OnboardingDraft.clear()"))
        XCTAssertGreaterThan(cleared.lowerBound, failedSave.lowerBound, "nur nach gelungenem Speichern")
        XCTAssertTrue(try body(of: "private func handleBackupImport(_ result: Result<[URL], Error>) {")
            .contains("OnboardingDraft.clear()"))
        XCTAssertTrue(try UISourceScan.code(of: "Settings/SettingsView.swift").contains("OnboardingDraft.defaultsKey"))
    }

    /// OB-15: solange eine Sicherung eingelesen wird, fuehrt weder "Weiter" noch "Fertig" weiter - sonst entstehen
    /// zwei Profile (das eingelesene und das aus dem Onboarding).
    func testRunningBackupImportBlocksContinueAndFinish() throws {
        XCTAssertTrue(try body(of: "private var stepNavigationBar: some View {").contains("|| backupImportRunning)"))
        XCTAssertTrue(try body(of: "private func finishOnboarding() {").contains("!backupImportRunning"))
    }
}
