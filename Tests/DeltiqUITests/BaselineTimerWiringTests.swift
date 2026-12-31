import XCTest

/// Verdrahtung der Zeittests im Start-Check (Review OB-09, OB-17). Quelltext-Pruefung: der Ablauf hat keine
/// testbare Laufzeit-Oberflaeche.
final class BaselineTimerWiringTests: XCTestCase {

    private func code() throws -> String {
        try UISourceScan.code(of: "Baseline/BaselineCheckFlowView.swift")
    }

    /// OB-09: war die Zeit schon abgelaufen, als die Seite wieder erschien, muss der Test trotzdem enden.
    func testExpiredTimersAreRecognisedWhenThePageReappears() throws {
        let source = try code()
        XCTAssertTrue(source.contains(".onChange(of: remaining == 0, initial: true)"))
        XCTAssertTrue(source.contains(".onChange(of: elapsedRaw >= 60, initial: true)"))
    }

    /// OB-09: wer die uebersprungene Rumpf-Karte wieder oeffnet, uebersprungt nicht mehr.
    func testReopeningASkippedCoreCardTakesTheSkipBack() throws {
        let body = try XCTUnwrap(UISourceScan.functionBody(startingAt: "private func resetModeIfSkipped(", in: try code()))
        XCTAssertTrue(body.contains("case .core: coreSkipped = false"))
    }

    /// OB-17: waehrend ein Zeittest laeuft, sperrt der Bildschirm nicht; beim Schliessen wird das zurueckgenommen.
    func testScreenStaysAwakeWhileATimerRuns() throws {
        let source = try code()
        XCTAssertTrue(source.contains(".onChange(of: keepsScreenAwake) { _, awake in setIdleTimer(disabled: awake) }"))
        XCTAssertTrue(source.contains(".onDisappear { setIdleTimer(disabled: false) }"))
    }
}
