import XCTest

/// Audit-Fund (Modul 11, Settings) — Gegenstueck zu
/// SettingsViewResetSaveErrorHandlingTests: RootView ist die Stelle, die
/// einen gescheiterten Reset-Save tatsaechlich sichtbar machen und einen
/// sicheren Retry anbieten muss, weil SettingsView zu dem Zeitpunkt schon
/// unmounted ist (siehe `resettingPlaceholder`-Doc-Kommentar).
final class RootViewResetRetryTests: XCTestCase {
    private var source: String {
        get throws {
            try String(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent("Sources/DeltiqUI/RootView.swift"),
                encoding: .utf8
            )
        }
    }

    func testPlaceholderShowsRetryOnFailure() throws {
        let text = try source
        XCTAssertTrue(text.contains("resetSaveFailureMessage.isEmpty"),
                      "resettingPlaceholder must branch on the failure flag instead of always showing the spinner")
        XCTAssertTrue(text.contains("retryFailedReset()"),
                      "the failure branch must offer a way to retry the save")
    }

    /// App-Review UI2-24: brach der erste Versuch beim Vormerken ab, liesse ein blosses Speichern den Rest stehen.
    func testRetryRunsTheWholeDeletionAgainBeforeSaving() throws {
        let text = try source
        guard let start = text.range(of: "private func retryFailedReset() {") else {
            return XCTFail("retryFailedReset() not found")
        }
        guard let end = text.range(of: "\n    }", range: start.upperBound..<text.endIndex) else {
            return XCTFail("end of retryFailedReset() not found")
        }
        let body = text[start.upperBound..<end.lowerBound]
        let wipe = try XCTUnwrap(body.range(of: "UserDataWipe.deleteForReset(in: modelContext)"))
        let save = try XCTUnwrap(body.range(of: "modelContext.save()"))
        XCTAssertLessThan(wipe.upperBound, save.lowerBound)
        let settings = try UISourceScan.code(of: "Settings/SettingsView.swift")
        XCTAssertTrue(settings.contains("UserDataWipe.deleteForReset(in: self.modelContext)"),
                      "reset and retry must delete the same records")
    }

    func testRelaunchRecoveryAlsoClearsFailureMessage() throws {
        let text = try source
        // Only at launch: the task runs again when the placeholder replaces the tabs (Review UI2-24).
        guard let start = text.range(of: "if !recoveredAtLaunch, isResetting {\n                isResetting = false") else {
            return XCTFail("DEL-134 relaunch-recovery block not found at the expected shape")
        }
        guard let end = text.range(of: "\n            }", range: start.upperBound..<text.endIndex) else {
            return XCTFail("end of relaunch-recovery block not found")
        }
        let body = text[start.upperBound..<end.lowerBound]
        XCTAssertTrue(body.contains("resetSaveFailureMessage = \"\""),
                      "a stuck failure message from a previous run must not survive past a relaunch")
    }
}
