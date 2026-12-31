import XCTest

/// Review UI1-04 und UI1-20: die Regeln leben in der Ansicht, daher Quelltext-Pruefung (kein Render-Harness).
final class MeasurementFormGuardTests: XCTestCase {
    private var view: String {
        get throws { try UISourceScan.code(of: "MeasurementView.swift") }
    }

    func testAPendingDeleteBlocksSavingAndRunsWhenTheScreenIsLeft() throws {
        let save = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func save(profile:", in: try view))
        XCTAssertTrue(save.contains("!isDeletePending"))
        let leave = try XCTUnwrap(UISourceScan.functionBody(startingAt: ".onDisappear {", in: try view))
        XCTAssertTrue(leave.contains("commitPendingDelete()"))
    }

    func testAWeightTakenFromHealthIsNotWrittenBackAsNew() throws {
        let save = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func save(profile:", in: try view))
        XCTAssertTrue(save.contains("weightKg: weightFromHealth ? nil : measurement.weightKg"))
    }
}
