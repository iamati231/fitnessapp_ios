import Foundation
import XCTest

/// Review TR2 (30.12.2026), Protokollieren im Training: Stellen, an denen Daten verloren gingen oder unsichtbar
/// weiterzaehlten. Die Werte selbst (Vorbelegung, Satzzahl) prueft `SetSlotsTests`.
final class StrengthLoggingAuditTests: XCTestCase {
    /// TR2-02: ein Tab-Wechsel loeschte ein spontanes Training, dem nur der erste Haken fehlte.
    func testTheEmptyAdHocSweepIgnoresTabSwitches() throws {
        let body = try body("private func sweepEmptyAdHocSession() {", in: "Workout/ActiveWorkoutView.swift")
        let guardRange = try XCTUnwrap(body.range(of: "guard navigation.selectedTab == .plan else { return }"))
        let deleteRange = try XCTUnwrap(body.range(of: "modelContext.delete(session)"))
        XCTAssertLessThan(guardRange.lowerBound, deleteRange.lowerBound)
    }

    /// TR2-15: beim Abhaken mit offener Tastatur gelten dieselben Grenzen wie in den `.onChange` der Felder.
    func testLoggingClampsWeightAndReps() throws {
        let body = try body("private func logCurrentValues() {", in: "Workout/SetRow.swift")
        XCTAssertTrue(body.contains("PlateCalculator.maxTargetKg"))
        XCTAssertTrue(body.contains("min(reps, Self.maxPlausibleReps)"))
    }

    /// TR2-16: nach dem Bearbeiten einer spontanen Uebung bleibt jeder geloggte Satz sichtbar.
    func testEditingAnAdHocExerciseKeepsLoggedSetsVisible() throws {
        let code = try UISourceScan.code(of: "Workout/ActiveWorkoutView.swift")
        let clamp = try XCTUnwrap(code.range(of: "exercise.sets = SetSlots.count(exercise.sets, covering: logged)"))
        let snapshot = try XCTUnwrap(code.range(of: "TrainingDayContentSnapshotWriter.recordAdHocExerciseEdited("))
        XCTAssertLessThan(clamp.lowerBound, snapshot.lowerBound)
    }

    private func body(_ marker: String, in file: String) throws -> String {
        try XCTUnwrap(UISourceScan.functionBody(startingAt: marker, in: try UISourceScan.code(of: file)), marker)
    }
}
