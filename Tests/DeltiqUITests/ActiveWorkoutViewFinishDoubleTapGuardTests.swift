import XCTest

/// Ponytail-Audit-Fund (2026-12-01, aktives Training/Finish-Sheet): der
/// "Speichern"-Button in `FinishWorkoutSheet` hatte keine Doppel-Tap-Sperre.
/// Waehrend die Sheet-Dismiss-Animation lief, blieb er antippbar - ein
/// zweiter Tap rief `onConfirm` -> `finishWorkout()` ein zweites Mal auf.
/// `PersonalRecordSync.recordPRs` prueft nur `session.isCompleted` (vom
/// ersten Tap bereits gesetzt), nicht ob die Session schon verarbeitet
/// wurde - der zweite Durchlauf legte deshalb jeden erkannten Rekord
/// nochmal an, und `ProgressionApplicator` rechnete die Gewichtsempfehlung
/// ein zweites Mal auf den bereits erhoehten Wert drauf.
///
/// Kein ViewInspector/XCUITest-Harness vorhanden - folgt dem etablierten
/// Source-Inspection-Muster (siehe ActiveWorkoutViewFinishRollbackTests).
final class ActiveWorkoutViewFinishDoubleTapGuardTests: XCTestCase {
    private var source: String {
        get throws {
            try String(
                contentsOf: URL(fileURLWithPath: #filePath)
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .deletingLastPathComponent()
                    .appendingPathComponent("Sources/DeltiqUI/Workout/ActiveWorkoutView.swift"),
                encoding: .utf8
            )
        }
    }

    private var actionButtonsBody: Substring {
        get throws {
            let text = try source
            guard let start = text.range(of: "private var actionButtons: some View {") else {
                XCTFail("FinishWorkoutSheet.actionButtons not found at the expected signature")
                return Substring("")
            }
            guard let end = text.range(of: "\n    }", range: start.upperBound..<text.endIndex) else {
                XCTFail("end of actionButtons not found")
                return Substring("")
            }
            return text[start.upperBound..<end.lowerBound]
        }
    }

    func testFinishWorkoutSheetHasSavingGuardState() throws {
        XCTAssertTrue(try source.contains("@State private var isSaving = false"),
                      "FinishWorkoutSheet needs an isSaving guard flag, matching the established "
                          + "save-button pattern (e.g. NewCustomExerciseSheet, RecipeDetailView)")
    }

    func testActionButtonGuardsReentrancyBeforeCallingOnConfirm() throws {
        let body = try actionButtonsBody
        guard let guardRange = body.range(of: "guard !isSaving else { return }") else {
            return XCTFail("actionButtons' Button action must guard against a re-entrant tap")
        }
        guard let setRange = body.range(of: "isSaving = true", range: guardRange.upperBound..<body.endIndex) else {
            return XCTFail("actionButtons must set isSaving = true before invoking onConfirm")
        }
        guard let confirmRange = body.range(of: "onConfirm(selected, selectedGear)") else {
            return XCTFail("actionButtons must still call onConfirm")
        }
        XCTAssertTrue(guardRange.lowerBound < confirmRange.lowerBound,
                      "the re-entrancy guard must run before onConfirm, not after")
        XCTAssertTrue(setRange.lowerBound < confirmRange.lowerBound,
                      "isSaving must be set to true before onConfirm (finishWorkout) runs, so a second "
                          + "near-simultaneous tap is blocked even before SwiftUI re-renders the button")
    }

    func testActionButtonIsDisabledWhileSaving() throws {
        let body = try actionButtonsBody
        XCTAssertTrue(body.contains(".disabled(isSaving)"),
                      "the save button must visually disable itself while a save is already in flight")
    }
}
