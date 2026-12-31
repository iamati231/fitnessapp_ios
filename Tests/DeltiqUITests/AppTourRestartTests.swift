import XCTest

/// Review OB-12: aus den Einstellungen beginnt die Tour direkt bei Schritt 1. Ohne `initial: true` lief der
/// Handler dafuer nie, das Blatt blieb gross und der Tab stehen.
final class AppTourRestartTests: XCTestCase {

    func testStepHandlerAlsoRunsForTheFirstStep() throws {
        let code = try UISourceScan.code(of: "AppTour/AppTourSheet.swift")
        XCTAssertTrue(code.contains(".onChange(of: phase, initial: true)"))
    }
}
